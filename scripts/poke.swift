// Sends a command to an app started with --debug: swift scripts/poke.swift toggle
import Foundation
DistributedNotificationCenter.default().postNotificationName(.init("nextup.debug"), object: CommandLine.arguments.dropFirst().joined(separator: " "), userInfo: nil, deliverImmediately: true)
