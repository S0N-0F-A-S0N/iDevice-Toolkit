//
//  IPAPatcher.swift
//  iDevice Toolkit
//
//  Created by Jules on 8/22/25.
//

import Foundation
import ZIPFoundation

class IPAPatcher {

    enum PatcherError: Error {
        case urlNotReachable
        case unzipFailed
        case findPayloadFailed
        case findAppBundleFailed
        case noSigningIdentities
        case codesignFailed
    }

    func patchIPA(at ipaURL: URL, with dylibURL: URL,
                  log: @escaping (String) -> Void) throws {

        log("Starting to patch IPA at: \(ipaURL.path)")
        log("Dylib to inject: \(dylibURL.path)")

        let fileManager = FileManager.default
        let tempDirectory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        do {
            try fileManager.createDirectory(at: tempDirectory, withIntermediateDirectories: true, attributes: nil)
            log("Created temporary directory at: \(tempDirectory.path)")
        } catch {
            log("Failed to create temporary directory: \(error.localizedDescription)")
            throw error
        }

        // Unzip the IPA
        do {
            try fileManager.unzipItem(at: ipaURL, to: tempDirectory)
            log("Successfully unzipped IPA to temporary directory.")
        } catch {
            log("Failed to unzip IPA: \(error.localizedDescription)")
            throw PatcherError.unzipFailed
        }

        // Find the .app bundle
        guard let payloadURL = try? fileManager.contentsOfDirectory(at: tempDirectory,
                                                                   includingPropertiesForKeys: nil,
                                                                   options: .skipsHiddenFiles).first(where: { $0.lastPathComponent == "Payload" }) else {
            log("Could not find Payload directory in the unzipped IPA.")
            throw PatcherError.findPayloadFailed
        }

        guard let appBundleURL = try? fileManager.contentsOfDirectory(at: payloadURL,
                                                                    includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles).first(where: { $0.pathExtension == "app" }) else {
            log("Could not find .app bundle in the Payload directory.")
            throw PatcherError.findAppBundleFailed
        }

        log("Found .app bundle at: \(appBundleURL.path)")

        // Find executable
        let infoPlistURL = appBundleURL.appendingPathComponent("Info.plist")
        guard let infoPlistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: infoPlistData, options: [], format: nil) as? [String: Any],
              let executableName = plist["CFBundleExecutable"] as? String else {
            log("Could not find executable name in Info.plist.")
            throw PatcherError.findAppBundleFailed
        }
        let executableURL = appBundleURL.appendingPathComponent(executableName)
        log("Found executable at: \(executableURL.path)")

        // Create Frameworks directory
        let frameworksURL = appBundleURL.appendingPathComponent("Frameworks")
        do {
            try fileManager.createDirectory(at: frameworksURL, withIntermediateDirectories: true, attributes: nil)
            log("Created Frameworks directory.")
        } catch {
            log("Failed to create Frameworks directory: \(error.localizedDescription)")
            throw error
        }

        // Copy dylib/framework
        let isFramework = dylibURL.pathExtension == "framework"
        let dylibName = isFramework ? dylibURL.deletingPathExtension().lastPathComponent : dylibURL.lastPathComponent
        let destinationURL = frameworksURL.appendingPathComponent(dylibURL.lastPathComponent)

        do {
            try fileManager.copyItem(at: dylibURL, to: destinationURL)
            log("Copied \(dylibURL.lastPathComponent) to Frameworks directory.")
        } catch {
            log("Failed to copy dylib/framework: \(error.localizedDescription)")
            throw error
        }

        let dylibPathForInjection = isFramework ? "@rpath/\(dylibURL.lastPathComponent)/\(dylibName)" : "@rpath/\(dylibName)"

        // Inject dylib
        guard let optoolPath = Bundle.main.path(forResource: "optool", ofType: nil, inDirectory: "Vendor") else {
            log("optool not found in bundle.")
            throw PatcherError.findAppBundleFailed // A more specific error would be better
        }

        log("optool path: \(optoolPath)")

        let task = Process()
        task.launchPath = optoolPath
        task.arguments = ["install", "-c", "load", "-p", dylibPathForInjection, "-t", executableURL.path]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        task.launch()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if let output = String(data: data, encoding: .utf8) {
            log("optool output: \(output)")
        }

        task.waitUntilExit()

        if task.terminationStatus != 0 {
            log("optool failed with exit code \(task.terminationStatus).")
            throw PatcherError.findAppBundleFailed // A more specific error would be better
        }

        log("Dylib injection successful.")

        // Re-sign
        do {
            let identity = try findSigningIdentity(log: log)
            log("Found signing identity: \(identity)")
            try sign(bundleURL: appBundleURL, identity: identity, log: log)
            log("Successfully signed the app bundle.")
        } catch {
            log("Code signing failed: \(error.localizedDescription)")
            throw error
        }

        // Zip the result
        let patchedIPAName = ipaURL.deletingPathExtension().lastPathComponent + "-patched.ipa"
        let patchedIPAURL = tempDirectory.appendingPathComponent(patchedIPAName)

        do {
            try fileManager.zipItem(at: payloadURL, to: patchedIPAURL, shouldKeepParent: true, compressionMethod: .deflate)
            log("Successfully created patched IPA at: \(patchedIPAURL.path)")
        } catch {
            log("Failed to create patched IPA: \(error.localizedDescription)")
            throw error
        }
    }

    private func findSigningIdentity(log: @escaping (String) -> Void) throws -> String {
        let task = Process()
        task.launchPath = "/usr/bin/security"
        task.arguments = ["find-identity", "-v", "-p", "codesigning"]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        task.launch()
        task.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else {
            throw PatcherError.noSigningIdentities
        }

        let lines = output.split(whereSeparator: \.isNewline)
        for line in lines {
            if line.contains("iPhone Developer") {
                if let firstQuote = line.firstIndex(of: "\""), let lastQuote = line.lastIndex(of: "\"") {
                    let identity = String(line[line.index(after: firstQuote)..<lastQuote])
                    return identity
                }
            }
        }

        log("No valid signing identities found.")
        throw PatcherError.noSigningIdentities
    }

    private func sign(bundleURL: URL, identity: String, log: @escaping (String) -> Void) throws {
        log("Signing \(bundleURL.path) with identity \"\(identity)\"")
        let task = Process()
        task.launchPath = "/usr/bin/codesign"
        task.arguments = ["-f", "-s", identity, bundleURL.path]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        task.launch()
        task.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if let output = String(data: data, encoding: .utf8), !output.isEmpty {
            log("codesign output: \(output)")
        }

        if task.terminationStatus != 0 {
            log("codesign failed with exit code \(task.terminationStatus).")
            throw PatcherError.codesignFailed
        }
    }
}
