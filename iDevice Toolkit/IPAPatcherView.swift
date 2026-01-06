//
//  IPAPatcherView.swift
//  iDevice Toolkit
//
//  Created by Jules on 8/20/25.
//

import SwiftUI
import UniformTypeIdentifiers

struct IPAPatcherView: View {
    @State private var ipaURL: URL?
    @State private var dylibURL: URL?
    @State private var isPatching = false
    @State private var patchingLog = ""
    @State private var showFileImporter = false
    @State private var importerType: UTType?

    @StateObject private var patcher = IPAPatcher()
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        ZStack {
            ToolkitColors.background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerView

                ScrollView {
                    VStack(spacing: 20) {
                        selectionView

                        patchButton

                        logView
                    }
                    .padding()
                }
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [importerType ?? .item]) { result in
            switch result {
            case .success(let url):
                if importerType == .item { // Assuming .ipa
                    ipaURL = url
                } else { // Assuming .dylib or .framework
                    dylibURL = url
                }
            case .failure(let error):
                patchingLog += "Error selecting file: \(error.localizedDescription)\n"
            }
        }
    }

    private var headerView: some View {
        HStack {
            Button(action: {
                presentationMode.wrappedValue.dismiss()
            }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(ToolkitColors.accent.opacity(0.9))
            }
            .padding(.trailing, 8)

            Spacer()

            HStack(spacing: 8) {
                Image(systemName: "hammer.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(ToolkitColors.accent)

                Text("IPA Patcher")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
            }

            Spacer()

            // A spacer to balance the close button
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(.clear)
                .padding(.trailing, 8)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(
            Rectangle()
                .fill(ToolkitColors.headerBackground)
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        )
    }

    private var selectionView: some View {
        VStack(spacing: 16) {
            // IPA Selection
            Button(action: {
                importerType = UTType(filenameExtension: "ipa") ?? .item
                showFileImporter = true
            }) {
                HStack {
                    Image(systemName: "iphone.gen2")
                        .font(.title2)
                    VStack(alignment: .leading) {
                        Text("Select IPA")
                            .font(.headline)
                        Text(ipaURL?.lastPathComponent ?? "No file selected")
                            .font(.caption)
                            .foregroundColor(.gray)
                    }
                    Spacer()
                }
                .padding()
                .background(ToolkitColors.darkBlue)
                .cornerRadius(12)
            }

            // Dylib/Framework Selection
            Button(action: {
                // UTType doesn't have a standard dylib type, so we create a custom one.
                let dylibType = UTType(filenameExtension: "dylib") ?? .dynamicLibrary
                let frameworkType = UTType.framework
                importerType = dylibType
                showFileImporter = true
            }) {
                HStack {
                    Image(systemName: "curlybraces")
                        .font(.title2)
                    VStack(alignment: .leading) {
                        Text("Select Tweak")
                            .font(.headline)
                        Text(dylibURL?.lastPathComponent ?? "No .dylib or .framework selected")
                            .font(.caption)
                            .foregroundColor(.gray)
                    }
                    Spacer()
                }
                .padding()
                .background(ToolkitColors.darkBlue)
                .cornerRadius(12)
            }
        }
        .foregroundColor(.white)
    }

    private var patchButton: some View {
        Button(action: {
            isPatching = true
            patchingLog = ""
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    guard let ipaURL = ipaURL, let dylibURL = dylibURL else {
                        DispatchQueue.main.async {
                            patchingLog = "IPA and Dylib must be selected."
                            isPatching = false
                        }
                        return
                    }
                    try patcher.patchIPA(at: ipaURL, with: dylibURL) { logMessage in
                        DispatchQueue.main.async {
                            patchingLog += logMessage + "\n"
                        }
                    }
                    DispatchQueue.main.async {
                        isPatching = false
                    }
                } catch {
                    DispatchQueue.main.async {
                        patchingLog += "Error: \(error.localizedDescription)\n"
                        isPatching = false
                    }
                }
            }
        }) {
            HStack {
                Image(systemName: "bolt.fill")
                Text("Patch IPA")
                    .fontWeight(.bold)
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(ipaURL != nil && dylibURL != nil ? ToolkitColors.accent : ToolkitColors.darkBlue)
            .foregroundColor(.white)
            .cornerRadius(12)
        }
        .disabled(ipaURL == nil || dylibURL == nil || isPatching)
    }

    private var testButton: some View {
        Button(action: {
            isPatching = true
            patchingLog = "Starting test...\n"

            guard let ipaURL = Bundle.main.url(forResource: "TestApp", withExtension: "ipa", subdirectory: "TestResources"),
                  let dylibURL = Bundle.main.url(forResource: "optool", withExtension: nil, subdirectory: "Vendor") else {
                patchingLog += "Test files not found in bundle.\n"
                isPatching = false
                return
            }

            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try patcher.patchIPA(at: ipaURL, with: dylibURL) { logMessage in
                        DispatchQueue.main.async {
                            patchingLog += logMessage + "\n"
                        }
                    }
                    DispatchQueue.main.async {
                        patchingLog += "Test finished.\n"
                        isPatching = false
                    }
                } catch {
                    DispatchQueue.main.async {
                        patchingLog += "Error: \(error.localizedDescription)\n"
                        isPatching = false
                    }
                }
            }
        }) {
            HStack {
                Image(systemName: "ladybug.fill")
                Text("Run Test")
                    .fontWeight(.bold)
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(Color.orange)
            .foregroundColor(.white)
            .cornerRadius(12)
        }
        .disabled(isPatching)
    }

    private var logView: some View {
        VStack {
            if isPatching {
                ProgressView()
                    .padding()
            }

            ScrollView {
                Text(patchingLog)
                    .font(.footnote)
                    .foregroundColor(.gray)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 200)
            .padding()
            .background(ToolkitColors.darkBlue)
            .cornerRadius(12)
        }
    }
}

struct IPAPatcherView_Previews: PreviewProvider {
    static var previews: some View {
        IPAPatcherView()
    }
}
