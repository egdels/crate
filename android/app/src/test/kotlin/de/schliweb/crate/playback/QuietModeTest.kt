// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

package de.schliweb.crate.playback

import kotlin.test.Test
import kotlin.test.assertEquals

class QuietModeTest {
    /** [sets]: what Crate wrote, in order. */
    private class Phone(
        override var allowed: Boolean = true,
        filter: Int = QuietMode.ALL,
        override val ownMode: Boolean = false,
    ) : QuietMode.Phone {
        val sets = mutableListOf<Int>()
        var shown = filter
        override var filter: Int
            get() = shown
            set(value) { sets += value; if (!ownMode) shown = value }
    }

    private var kept = false
    private fun mode(phone: Phone, active: Boolean = false) = QuietMode(phone, active) { kept = it }

    @Test
    fun onWhilePlayingAndBackAfter() {
        val phone = Phone()
        val mode = mode(phone)
        mode.update(true)
        assertEquals(QuietMode.PRIORITY, phone.filter)
        assertEquals(true, kept)
        mode.update(true)                               // again: nothing new
        mode.update(false)
        assertEquals(QuietMode.ALL, phone.filter)
        assertEquals(false, kept)
    }

    @Test
    fun theUsersOwnDoNotDisturbStays() {
        val alarmsOnly = 4                              // INTERRUPTION_FILTER_ALARMS
        val phone = Phone(filter = alarmsOnly)
        val mode = mode(phone)
        mode.update(true)
        mode.update(false)
        assertEquals(alarmsOnly, phone.filter)
        assertEquals(false, kept)
        // Already on "priority only" by the user's hand: not Crate's to switch off.
        val own = Phone(filter = QuietMode.PRIORITY)
        mode(own).run { update(true); update(false) }
        assertEquals(QuietMode.PRIORITY, own.filter)
    }

    @Test
    fun changedByHandMeanwhileItIsLeftAlone() {
        val phone = Phone()
        val mode = mode(phone)
        mode.update(true)
        phone.filter = 3                                // the user chose total silence while listening
        mode.update(false)
        assertEquals(3, phone.filter)
        assertEquals(false, kept)
    }

    @Test
    fun withoutAccessNothingIsTouched() {
        val phone = Phone(allowed = false)
        val mode = mode(phone)
        mode.update(true)
        assertEquals(QuietMode.ALL, phone.filter)
        assertEquals(false, kept)
        // Access given while it plays: the next look switches it on.
        phone.allowed = true
        mode.update(true)
        assertEquals(QuietMode.PRIORITY, phone.filter)
    }

    @Test
    fun aProcessThatDiedWhilePlayingSwitchesBack() {
        val phone = Phone(filter = QuietMode.PRIORITY)
        kept = true
        mode(phone, active = true).start()
        assertEquals(QuietMode.ALL, phone.filter)
        assertEquals(false, kept)
        // Nothing left on and no mode of its own: a start touches nothing.
        val untouched = Phone(filter = QuietMode.PRIORITY)
        mode(untouched).start()
        assertEquals(emptyList(), untouched.sets)
    }

    @Test
    fun aModeOfItsOwnIsAlwaysTakenBack() {
        // Android 15 and later: the filter read is everything together,
        // what Crate writes is its own mode alone.
        val phone = Phone(ownMode = true)
        val mode = mode(phone)
        mode.update(true)
        phone.shown = 3                                 // the user chose total silence while listening
        mode.update(false)
        assertEquals(listOf(QuietMode.PRIORITY, QuietMode.ALL), phone.sets)
        assertEquals(false, kept)
        // And at a start, whatever the mark says.
        val later = Phone(ownMode = true, filter = QuietMode.PRIORITY)
        mode(later).start()
        assertEquals(listOf(QuietMode.ALL), later.sets)
    }
}
