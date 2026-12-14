//
//  ToneFileCatalog.swift
//  ToneCore
//
//  The canonical list of iOS call-recording disclosure tones. It lives in the
//  domain because it is domain knowledge — the wizard's channel detection,
//  the apply case and the app all need the same three files, and duplicating
//  the paths in each would let them drift.
//

import Foundation

public enum ToneFileCatalog {
    private static let greetingDir = "/var/mobile/Library/CallServices/Greetings/default"

    /// The three disclosure tones a tone operation covers.
    /// The middle one is optional on some iOS releases; a missing optional
    /// tone never blocks a decision.
    public static let standard: [ToneFile] = [
        ToneFile(
            name: "StartDisclosureWithTone.m4a",
            systemPath: greetingDir + "/StartDisclosureWithTone.m4a",
            backupName: "StartDisclosureWithTone.m4a",
            resourceName: "ToneZeroStartSilence",
            resourceExtension: "m4a",
            optional: false
        ),
        ToneFile(
            name: "StartDisclosure.caf",
            systemPath: greetingDir + "/StartDisclosure.caf",
            backupName: "StartDisclosure.caf",
            resourceName: "ToneZeroStartSilence",
            resourceExtension: "caf",
            optional: true
        ),
        ToneFile(
            name: "StopDisclosure.caf",
            systemPath: greetingDir + "/StopDisclosure.caf",
            backupName: "StopDisclosure.caf",
            resourceName: "ToneZeroStopSilence",
            resourceExtension: "caf",
            optional: false
        ),
    ]
}
