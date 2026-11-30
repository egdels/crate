// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The order of names in the grid and of tracks without numbers: case
/// and diacritics do not count, runs of digits compare by value ("Track
/// 2" before "Track 10"), and what is equal under that falls back to the
/// plain comparison, so the order is total.
///
/// The Kotlin core's `naturalCompare`, step for step (Paths.kt), in
/// place of `localizedStandardCompare`: that one follows the system's
/// language and ranks punctuation by its collation ("-" before "("),
/// so the two apps put some names in another order, and the Mac another
/// one in another language. `scripts/parity.sh` compares the two.
/// Negative, zero or positive, as a comparator's result.
func naturalCompare(_ a: String, _ b: String) -> Int {
    let x = Array(foldedForSorting(a).utf16)
    let y = Array(foldedForSorting(b).utf16)
    var i = 0
    var j = 0
    while i < x.count, j < y.count {
        if isDigit(x[i]), isDigit(y[j]) {
            var ei = i
            while ei < x.count, isDigit(x[ei]) { ei += 1 }
            var ej = j
            while ej < y.count, isDigit(y[ej]) { ej += 1 }
            let nx = x[i..<ei].drop { $0 == 0x30 }
            let ny = y[j..<ej].drop { $0 == 0x30 }
            if nx.count != ny.count { return nx.count < ny.count ? -1 : 1 }
            if let differing = zip(nx, ny).first(where: { $0 != $1 }) {
                return differing.0 < differing.1 ? -1 : 1
            }
            i = ei
            j = ej
        } else {
            if x[i] != y[j] { return x[i] < y[j] ? -1 : 1 }
            i += 1
            j += 1
        }
    }
    let left = x.count - i, right = y.count - j
    if left != right { return left < right ? -1 : 1 }
    // By UTF-16 code unit, as Kotlin compares strings.
    if a.utf16.elementsEqual(b.utf16) { return 0 }
    return a.utf16.lexicographicallyPrecedes(b.utf16) ? -1 : 1
}

/// A decimal digit of any script, as `Char.isDigit` on one UTF-16 unit.
private func isDigit(_ unit: UInt16) -> Bool {
    Unicode.Scalar(unit)?.properties.generalCategory == .decimalNumber
}

/// Decomposed, marks removed, lowercased, "ß" as "ss", and the letters
/// without a decomposition that sort as their base letters ("Øystein"
/// under O, "Æther" as "ae", "Łódź" under L).
private func foldedForSorting(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: continue
        default: scalars.append(scalar)
        }
    }
    var folded = ""
    for character in String(scalars).lowercased() {
        switch character {
        case "ß": folded += "ss"
        case "ø": folded += "o"
        case "æ": folded += "ae"
        case "œ": folded += "oe"
        case "ł": folded += "l"
        case "đ": folded += "d"
        default: folded.append(character)
        }
    }
    return folded
}
