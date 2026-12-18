// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

package de.schliweb.crate.core

/**
 * Tags and duration of an MP4 audio file (M4A, M4B): the `moov` atom's
 * `mvhd` for the duration and its `udta/meta/ilst` for the iTunes-style
 * tags. Walks the top-level atoms by size, so a `moov` written after
 * the audio (ffmpeg's default) costs one more read, not a pass over the
 * audio.
 */
object Mp4Metadata {
    class NotMp4 : java.io.IOException("not an MP4 file")

    /** Without [pictures] the covers stay unread: the scan wants the
     *  tags, and a cover of some megabytes read for each of sixteen
     *  files at once filled the heap. */
    fun read(source: ByteSource, pictures: Boolean = true): ParsedTags {
        var offset = 0L
        var seen = 0
        while (offset + 8 <= source.size && seen < 64) {
            val header = source.read(offset, 16)
            if (header.size < 8) break
            var size = header.u32(0)
            val type = String(header, 4, 4, Charsets.ISO_8859_1)
            var headerSize = 8
            if (size == 1L && header.size >= 16) {
                size = header.u64(8)
                headerSize = 16
            } else if (size == 0L) {
                size = source.size - offset
            }
            if (seen == 0 && type != "ftyp") throw NotMp4()
            if (size < headerSize) break
            // An atom that claims more than the file holds ends there.
            val end = if (size > source.size - offset) source.size else offset + size
            if (type == "moov") return parseMoov(moovParts(source, offset + headerSize, end, pictures))
            offset = end
            seen++
        }
        return ParsedTags(TrackMetadata(), emptyList())
    }

    /** Only the `mvhd` and `udta` children of the `moov` body between
     *  [from] and [to] (and a `meta` put straight into `moov`), each
     *  with its header and joined, so [parseMoov] sees them as siblings.
     *  The `trak` atoms in between hold the sample tables, about 600 KB
     *  per hour of audio (`stsz`), and come before `udta` in iTunes'
     *  and ffmpeg's order: reading moov whole cost megabytes per
     *  audiobook, and a cap cut a long book's tags off. A small `udta`
     *  is read in one piece; a big one is big by its cover, and is put
     *  together again from its items without the cover unless the
     *  [pictures] are asked for, and beyond [MAX_PART] in any case. */
    private fun moovParts(source: ByteSource, from: Long, to: Long, pictures: Boolean): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        for (box in boxes(source, from, minOf(to, source.size))) {
            when (box.type) {
                "mvhd" -> if (box.size <= SMALL_PART) out.write(source.read(box.start, box.size.toInt()))
                "udta", "meta" -> when {
                    box.size <= SMALL_PART || (pictures && box.size <= MAX_PART) ->
                        out.write(source.read(box.start, box.size.toInt()))
                    else -> out.write(withoutCovers(source, box, depth = 0))
                }
            }
        }
        return out.toByteArray()
    }

    private const val SMALL_PART = 256L * 1024
    private const val MAX_PART = 16L * 1024 * 1024
    /** The most one tag may hold when the items are read one by one. */
    private const val MAX_ITEM = 1024L * 1024

    /** An atom in the file: [start] is its header's offset, [body] its
     *  content's, [size] counts both. */
    private class Box(val type: String, val start: Long, val body: Long, val size: Long) {
        val end: Long get() = start + size
    }

    /** The atoms between [from] and [to], by their headers alone. */
    private fun boxes(source: ByteSource, from: Long, to: Long): List<Box> {
        val out = mutableListOf<Box>()
        var offset = from
        while (offset + 8 <= to && out.size < 4096) {
            val header = source.read(offset, 16)
            if (header.size < 8) break
            var size = header.u32(0)
            var headerSize = 8
            if (size == 1L && header.size >= 16) {
                size = header.u64(8)
                headerSize = 16
            } else if (size == 0L) {
                size = to - offset
            }
            if (size < headerSize || size > to - offset) break
            out.add(Box(String(header, 4, 4, Charsets.ISO_8859_1), offset, offset + headerSize, size))
            offset += size
        }
        return out
    }

    /** [box] (`udta`, `meta` or `ilst`) as it would be without `covr`:
     *  header, the containers on the way to the items rebuilt the same
     *  way, every other child as it is unless it is huge. */
    private fun withoutCovers(source: ByteSource, box: Box, depth: Int): ByteArray {
        val body = java.io.ByteArrayOutputStream()
        var from = box.body
        if (box.type == "meta") {
            val probe = source.read(from, 8)
            if (probe.size == 8 && !startsWithAtom(probe, 0)) {
                body.write(probe, 0, 4) // version and flags
                from += 4
            }
        }
        for (child in boxes(source, from, box.end)) {
            when {
                child.type == "covr" -> {}
                (child.type == "meta" || child.type == "ilst") && depth < 3 -> body.write(withoutCovers(source, child, depth + 1))
                child.size <= MAX_ITEM -> body.write(source.read(child.start, child.size.toInt()))
            }
        }
        val content = body.toByteArray()
        val size = content.size + 8
        val header = byteArrayOf((size ushr 24).toByte(), (size ushr 16).toByte(), (size ushr 8).toByte(), size.toByte()) +
            box.type.toByteArray(Charsets.ISO_8859_1)
        return header + content
    }

    /** Whether an atom of a kind `meta` holds starts at [at]: then
     *  `meta` has no version and flags in front of its children
     *  (QuickTime writes it so), which read as four bytes of nothing
     *  before the first child otherwise. */
    private fun startsWithAtom(b: ByteArray, at: Int): Boolean =
        at + 8 <= b.size && String(b, at + 4, 4, Charsets.ISO_8859_1) in META_CHILDREN

    private val META_CHILDREN = setOf("hdlr", "ilst", "keys", "free", "mhdr")

    private class Atom(val type: String, val start: Int, val end: Int)

    /** Child atoms of [b] between [from] and [to]. */
    private fun children(b: ByteArray, from: Int, to: Int): List<Atom> {
        val out = mutableListOf<Atom>()
        var pos = from
        while (pos >= 0 && pos + 8 <= to) {
            var size = b.u32(pos)
            var headerSize = 8
            if (size == 1L && pos + 16 <= to) {
                size = b.u64(pos + 8)
                headerSize = 16
            } else if (size == 0L) {
                size = (to - pos).toLong()
            }
            // Compared against what is left, not added to the position:
            // a 64-bit size near the top made that sum negative, the
            // check passed, and the walk went backwards for ever, an
            // atom to the list each time, until the heap was full.
            if (size < headerSize || size > to - pos) break
            out.add(Atom(String(b, pos + 4, 4, Charsets.ISO_8859_1), pos + headerSize, pos + size.toInt()))
            pos += size.toInt()
        }
        return out
    }

    /** The children of a `meta` atom, with or without its version. */
    private fun metaChildren(b: ByteArray, meta: Atom): List<Atom> =
        children(b, if (startsWithAtom(b, meta.start)) meta.start else minOf(meta.start + 4, meta.end), meta.end)

    /** Text atoms some writers mark with data type 0 instead of 1. */
    private val TEXT_ITEMS = setOf("aART", "soar", "soaa", "soal", "sonm", "soco")

    private fun parseMoov(moov: ByteArray): ParsedTags {
        var duration = 0.0
        val text = LinkedHashMap<String, String>()
        val pictures = mutableListOf<Picture>()
        var track: Pair<Int?, Int?>? = null
        var disc: Pair<Int?, Int?>? = null
        var genreIndex: Int? = null
        var compilation = false
        for (atom in children(moov, 0, moov.size)) {
            when (atom.type) {
                "mvhd" -> duration = mvhdDuration(moov, atom)
                // In `udta` as iTunes and ffmpeg write it, or straight in `moov`.
                "udta", "meta" -> for (meta in if (atom.type == "meta") listOf(atom) else children(moov, atom.start, atom.end)) {
                    if (meta.type != "meta") continue
                    for (ilst in metaChildren(moov, meta)) {
                        if (ilst.type != "ilst") continue
                        for (item in children(moov, ilst.start, ilst.end)) {
                            if (item.type == "----") {
                                // A freeform item: mean (the namespace), name, data.
                                // Keyed "----:name"; ReplayGain and Sound Check live here.
                                var name: String? = null
                                var value: String? = null
                                for (part in children(moov, item.start, item.end)) {
                                    if (part.end - part.start <= 4) continue
                                    when (part.type) {
                                        "name" -> name = String(moov, part.start + 4, part.end - part.start - 4, Charsets.UTF_8)
                                        "data" -> if (part.end - part.start > 8 && moov.u32(part.start).toInt() and 0xffffff == 1) {
                                            value = String(moov, part.start + 8, part.end - part.start - 8, Charsets.UTF_8).trim()
                                        }
                                    }
                                }
                                if (name != null && !value.isNullOrEmpty()) text.putIfAbsent("----:${name.lowercase()}", value)
                                continue
                            }
                            for (data in children(moov, item.start, item.end)) {
                                if (data.type != "data" || data.end - data.start < 8) continue
                                val kind = moov.u32(data.start).toInt() and 0xffffff
                                val payloadStart = data.start + 8
                                val payload = moov.copyOfRange(payloadStart, data.end)
                                when (item.type) {
                                    "trkn" -> if (payload.size >= 6) track = nonZero(payload.u16(2)) to nonZero(payload.u16(4))
                                    "disk" -> if (payload.size >= 6) disc = nonZero(payload.u16(2)) to nonZero(payload.u16(4))
                                    "gnre" -> if (payload.size >= 2) genreIndex = payload.u16(0)
                                    // A one-byte integer atom; iTunes writes 1 when set.
                                    "cpil" -> if (payload.isNotEmpty()) compilation = payload.last().toInt() != 0
                                    "covr" -> if (payload.isNotEmpty()) {
                                        pictures.add(Picture(3, if (kind == 14) "image/png" else "image/jpeg", payload))
                                    }
                                    else -> if ((kind == 1 || kind == 0 && (item.type.startsWith("©") || item.type in TEXT_ITEMS)) && item.type !in text) {
                                        val value = String(payload, Charsets.UTF_8).trim()
                                        if (value.isNotEmpty()) text[item.type] = value
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        val gains = gains(text)
        val metadata = TrackMetadata(
            title = text["©nam"],
            artist = text["©ART"],
            albumArtist = text["aART"],
            album = text["©alb"],
            trackNumber = track?.first,
            trackTotal = track?.second,
            discNumber = disc?.first,
            discTotal = disc?.second,
            year = text["©day"]?.let(TagText::year),
            // The binary gnre atom is 1-based into the ID3v1 list; the text
            // form may still carry "(17)".
            genre = text["©gen"]?.let(TagText::genre) ?: genreIndex?.let { Id3v1Genres.name(it - 1) },
            composer = text["©wrt"],
            compilation = compilation,
            artistSort = text["soar"],
            albumArtistSort = text["soaa"],
            albumSort = text["soal"],
            trackGain = gains.first,
            albumGain = gains.second,
            duration = duration,
        )
        return ParsedTags(metadata, pictures, lyrics = text["©lyr"])
    }

    private fun nonZero(n: Int): Int? = if (n == 0) null else n

    private fun gains(text: Map<String, String>): Pair<Double?, Double?> = ReplayGain.gains(
        track = text["----:replaygain_track_gain"]?.let(ReplayGain::decibels),
        trackPeak = text["----:replaygain_track_peak"]?.let(ReplayGain::peak),
        album = text["----:replaygain_album_gain"]?.let(ReplayGain::decibels),
        albumPeak = text["----:replaygain_album_peak"]?.let(ReplayGain::peak),
        soundCheck = text["----:itunnorm"]?.let(ReplayGain::soundCheck),
    )

    private fun mvhdDuration(b: ByteArray, atom: Atom): Double {
        if (atom.end <= atom.start) return 0.0
        val version = b.u8(atom.start)
        return if (version == 1) {
            if (atom.end - atom.start < 32) return 0.0
            val timescale = b.u32(atom.start + 20)
            val duration = b.u64(atom.start + 24)
            // All ones is "unknown", not 49 days or a negative length.
            if (timescale > 0 && duration > 0) duration.toDouble() / timescale else 0.0
        } else {
            if (atom.end - atom.start < 24) return 0.0
            val timescale = b.u32(atom.start + 12)
            val duration = b.u32(atom.start + 16)
            if (timescale > 0 && duration != 0xffffffffL) duration.toDouble() / timescale else 0.0
        }
    }
}
