// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

package de.schliweb.crate.playback

import android.app.NotificationManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Other apps' notification sounds break into what plays, and the music
 * is turned down for each of them. An app cannot silence them one by
 * one; what it can do, once the user has let it (Settings, "Do not
 * disturb" access), is switch "do not disturb" on. Crate does that
 * while something plays and back when it stops (Wave's, taken over):
 *
 * - only if the phone was not in "do not disturb" already: then it is the
 *   user's own and stays as it is;
 * - "priority only", so what the user lets through (calls, alarms) still
 *   comes through;
 * - back only if it is still what Crate set: switched off or changed by
 *   hand meanwhile, it is left alone. From Android 15 on the phone keeps
 *   what an app switches as a mode of that app's ("Do Not Disturb
 *   (Crate)") beside the user's own: there Crate's is always taken
 *   back, and the user's stays whatever it is. (Left on there because
 *   the user had chosen total silence meanwhile, Crate's mode stayed on
 *   for good: seen on the emulator.)
 *
 * [active] is kept by the caller across restarts: a process that died
 * while playing finds it set and switches back.
 */
class QuietMode(private val phone: Phone, private var active: Boolean, private val keep: (Boolean) -> Unit) {
    /** The phone's "do not disturb", as far as Crate needs it. */
    interface Phone {
        val allowed: Boolean
        /** What Crate switches is a mode of its own beside the user's. */
        val ownMode: Boolean
        var filter: Int
    }

    /** [wanted]: something plays and the user has asked for quiet. */
    fun update(wanted: Boolean) {
        if (wanted) {
            if (!active && phone.allowed && phone.filter == ALL) {
                phone.filter = PRIORITY
                set(true)
            }
        } else if (active) {
            takeBack()
        }
    }

    /** A new process: whatever an earlier one left on is taken back,
     *  also where it died before the mark was written. */
    fun start() {
        if (active || phone.ownMode) takeBack()
    }

    private fun takeBack() {
        if (phone.allowed && (phone.ownMode || phone.filter == PRIORITY)) phone.filter = ALL
        if (active) set(false)
    }

    private fun set(value: Boolean) {
        active = value
        keep(value)
    }

    companion object {
        const val ALL = NotificationManager.INTERRUPTION_FILTER_ALL
        const val PRIORITY = NotificationManager.INTERRUPTION_FILTER_PRIORITY
    }
}

/** Whether the user wants quiet while playing (`crate.xml`, shared by the screen and the service). */
class QuietSetting(context: Context) {
    private val prefs: SharedPreferences = context.getSharedPreferences("crate", Context.MODE_PRIVATE)
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val _enabled = MutableStateFlow(prefs.getBoolean(ENABLED, false))
    val enabled: StateFlow<Boolean> = _enabled.asStateFlow()
    private val listeners = mutableListOf<() -> Unit>()

    /** Whether the user has given Crate access to "do not disturb". */
    val allowed: Boolean get() = manager.isNotificationPolicyAccessGranted

    fun set(value: Boolean) {
        prefs.edit().putBoolean(ENABLED, value).apply()
        _enabled.value = value
        changed()
    }

    /** The setting or the access may have changed: the service looks again. */
    fun changed() = listeners.toList().forEach { it() }

    fun listen(listener: () -> Unit) {
        listeners += listener
    }

    fun forget(listener: () -> Unit) {
        listeners -= listener
    }

    /** The switch for the service: the phone's filter, and the mark that Crate set it. */
    fun mode(): QuietMode = QuietMode(
        object : QuietMode.Phone {
            override val allowed get() = manager.isNotificationPolicyAccessGranted
            override val ownMode get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM
            override var filter: Int
                get() = manager.currentInterruptionFilter
                set(value) = manager.setInterruptionFilter(value)
        },
        prefs.getBoolean(ACTIVE, false),
    ) { prefs.edit().putBoolean(ACTIVE, it).apply() }

    private companion object {
        const val ENABLED = "quietWhilePlaying"
        const val ACTIVE = "quietSetByCrate"
    }
}
