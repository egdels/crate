// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

package de.schliweb.crate.playback

import android.net.Uri
import android.os.Bundle
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import de.schliweb.crate.CrateApplication
import de.schliweb.crate.core.Album
import de.schliweb.crate.core.ReplayGain
import de.schliweb.crate.core.Track

/**
 * The media items the player gets: id, URI, the tags the notification
 * shows, the album's artwork URI and the loudness correction in the
 * extras. Built here for the view model (play, Play Next, restore on
 * launch) and the service (the system's playback resumption) alike.
 * [asAlbum] picks the album gain over the track gain, as ReplayGain
 * intends for listening to a record as a whole.
 */
@androidx.annotation.OptIn(UnstableApi::class)
fun mediaItems(app: CrateApplication, tracks: List<Track>, albums: List<Album>, asAlbum: Boolean): List<MediaItem> {
    val byPath = albumsByTrack(albums)
    val albumMean = if (asAlbum) ReplayGain.albumMean(tracks) else null
    // The file's ReplayGain tags when it has them, else the measurement
    // (the album's, gated over all its tracks, when every one of them is
    // measured), else its Sound Check value, else nothing.
    val loudness = app.loudness.loudness
    val measuredAlbum = if (asAlbum) loudness.albumGain(tracks) else null
    return tracks.map { track ->
        val measured = if (track.albumGain == null) loudness.measurement(track) else null
        val gain = when {
            measured != null -> measuredAlbum ?: measured.gain ?: 0.0
            else -> ReplayGain.playbackGain(track, asAlbum, albumMean)
        }
        mediaItem(app, track, byPath[track.id], gain, asAlbum)
    }
}

/** The album of every track, by the track's id, made once for a list
 *  of albums: made anew for every call, a tap on one track went through
 *  the whole library first. The list is the library's own, replaced as
 *  a whole when it changes. */
private fun albumsByTrack(albums: List<Album>): Map<String, Album> {
    lastAlbums?.let { (list, map) -> if (list === albums) return map }
    val map = HashMap<String, Album>()
    for (album in albums) for (track in album.tracks) map[track.id] = album
    lastAlbums = albums to map
    return map
}

@Volatile
private var lastAlbums: Pair<List<Album>, Map<String, Album>>? = null

/**
 * The media items of a queue that was written down: with [asAlbum] the
 * album it was started with is its first track's, and tracks queued
 * after it from elsewhere (Play Next) are not part of it. They are
 * levelled on their own, as they were when they were added; one album
 * gain over all of them took the guest into the album's measurement.
 */
fun restoredItems(app: CrateApplication, tracks: List<Track>, albums: List<Album>, asAlbum: Boolean): List<MediaItem> {
    val first = tracks.firstOrNull()
    val album = if (asAlbum && first != null) albums.firstOrNull { album -> album.tracks.any { it.id == first.id } } else null
    if (album == null) return mediaItems(app, tracks, albums, asAlbum)
    val ids = album.tracks.mapTo(HashSet()) { it.id }
    val (inAlbum, guests) = tracks.partition { it.id in ids }
    if (guests.isEmpty()) return mediaItems(app, tracks, albums, asAlbum = true)
    val ofAlbum = ArrayDeque(mediaItems(app, inAlbum, albums, asAlbum = true))
    val ofGuests = ArrayDeque(mediaItems(app, guests, albums, asAlbum = false))
    return tracks.map { if (it.id in ids) ofAlbum.removeFirst() else ofGuests.removeFirst() }
}

@androidx.annotation.OptIn(UnstableApi::class)
private fun mediaItem(app: CrateApplication, track: Track, album: Album?, gain: Double, asAlbum: Boolean): MediaItem {
    val metadata = MediaMetadata.Builder()
        .setTitle(track.title)
        .setArtist(track.artist)
        .setAlbumTitle(track.album ?: album?.title)
        .setAlbumArtist(track.albumArtist ?: album?.artist)
        .setTrackNumber(track.trackNumber)
        .setTotalTrackCount(track.trackTotal)
        .setDiscNumber(track.discNumber)
        .setReleaseYear(track.year)
        .setGenre(track.genre)
        .setArtworkUri(album?.let { ArtworkBitmapLoader.uri(app.artwork.key(it)) })
        .setExtras(Bundle().apply {
            putDouble(PlaybackService.KEY_GAIN, gain)
            putBoolean(PlaybackService.KEY_AS_ALBUM, asAlbum)
        })
        .build()
    return MediaItem.Builder()
        .setMediaId(track.id)
        .setUri(Uri.parse(track.uri))
        .setMediaMetadata(metadata)
        .build()
}
