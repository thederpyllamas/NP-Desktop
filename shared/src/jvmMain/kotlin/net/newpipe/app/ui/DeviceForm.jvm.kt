/*
 * SPDX-FileCopyrightText: 2026 NewPipe e.V. <https://newpipe-ev.de>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

package net.newpipe.app.ui

import java.awt.GraphicsEnvironment

/**
 * The desktop build (Windows, Linux) is laid out for pointer input by default.
 *
 * A phone-sized portrait display, as an ARM phone running Arch Linux ARM reports, switches the
 * shell to the touch layout on its own: no navigation is hidden behind a hover gesture and the
 * window opens at the size of the screen. Any machine can force a layout with the environment
 * variable `NP_FORM` or the Java system property `newpipe.form`, set to `desktop`, `phone` or
 * `tv`. The default stays [DeviceForm.DESKTOP] for a landscape display, so the regular desktop
 * behavior never changes unless the override is present.
 */
actual val currentDeviceForm: DeviceForm = run {
    val override = (
        System.getProperty("newpipe.form")
            ?: System.getenv("NP_FORM")
        )?.trim()?.lowercase()
    when (override) {
        "tv", "television" -> DeviceForm.TV
        "phone", "mobile", "touch", "portrait" -> DeviceForm.PHONE
        "desktop" -> DeviceForm.DESKTOP
        else -> if (isHandheldDisplay()) DeviceForm.PHONE else DeviceForm.DESKTOP
    }
}

/** Widest screen (in dp) that still counts as a phone rather than a desktop display. */
private const val HANDHELD_MAX_WIDTH_DP = 900f

/**
 * A handheld display is portrait and narrow. Desktops are landscape even when the screen is
 * small, so the orientation is part of the test; `NP_FORM` overrides it either way.
 */
private fun isHandheldDisplay(): Boolean = runCatching {
    val configuration = GraphicsEnvironment.getLocalGraphicsEnvironment()
        .defaultScreenDevice.defaultConfiguration
    val scale = configuration.defaultTransform.scaleX.takeIf { it > 0f } ?: 1f
    val width = configuration.bounds.width / scale
    val height = configuration.bounds.height / scale
    height > width && width <= HANDHELD_MAX_WIDTH_DP
}.getOrDefault(false)
