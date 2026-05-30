//
//  ContentView.swift
//  nostr-passkey-poc
//
//  Created by Andreas Schjønhaug on 30/05/2026.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var model = PasskeyPOCViewModel()

    var body: some View {
        NavigationStack {
            Group {
                switch model.screen {
                case .welcome:
                    WelcomeView(model: model)
                case .chooseName:
                    ChooseNameView(model: model)
                case .timeline:
                    TimelineView(model: model)
                }
            }
            .disabled(model.isWorking)
            .tint(.appPurple)
            .sheet(isPresented: $model.isSecurityPresented, onDismiss: {
                model.dismissSecurity()
            }) {
                NavigationStack {
                    SecurityView(model: model)
                        .tint(.appPurple)
                }
            }
            .sheet(item: $model.browserURL) { browser in
                SafariView(url: browser.url)
                    .ignoresSafeArea()
            }
        }
    }
}

private struct WelcomeView: View {
    @ObservedObject var model: PasskeyPOCViewModel

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Spacer()
                        Image("OnboardingIcon")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 112, height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .accessibilityHidden(true)
                        Spacer()
                    }

                    Label("Nostr without key management", systemImage: "faceid")
                        .font(.title2)
                    Text("Use Face ID and a synced passkey to post, restore, and pick up your notes. No keys to copy, no secret strings to save before you can start.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            Section {
                Button {
                    model.getStarted()
                } label: {
                    if model.isWorking {
                        HStack {
                            ProgressView()
                            Text("Get started")
                        }
                    } else {
                        Label("Get started", systemImage: "key.fill")
                    }
                }
                .disabled(model.isWorking)
            }

            if !model.statusMessage.isEmpty {
                Section {
                    Text(model.statusMessage)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(model.hasLocalOnboarding ? "Welcome back" : "Nostr Passkey")
    }
}

private struct ChooseNameView: View {
    @ObservedObject var model: PasskeyPOCViewModel

    var body: some View {
        Form {
            Section {
                Label("Choose a display name", systemImage: "person.crop.circle")
                TextField("Display name", text: $model.displayName)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.continue)
                    .onSubmit {
                        if model.canContinueWithName {
                            model.finishNameSelection()
                        }
                    }
            }

            Section {
                Button {
                    model.finishNameSelection()
                } label: {
                    if model.isWorking {
                        HStack {
                            ProgressView()
                            Text("Continue")
                        }
                    } else {
                        Label("Continue", systemImage: "checkmark.circle.fill")
                    }
                }
                .disabled(!model.canContinueWithName)
            }

            if !model.statusMessage.isEmpty {
                Section {
                    Text(model.statusMessage)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Profile")
    }
}

private struct TimelineView: View {
    @ObservedObject var model: PasskeyPOCViewModel
    @FocusState private var isNoteEditorFocused: Bool

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label(model.titleName, systemImage: "person.crop.circle")
                        .font(.headline)
                }
            }

            Section {
                TextEditor(text: $model.noteDraft)
                    .focused($isNoteEditorFocused)
                    .frame(minHeight: 96)
                    .overlay(alignment: .topLeading) {
                        if model.noteDraft.isEmpty {
                            Text("Write a note")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }

                Button {
                    model.postNote()
                } label: {
                    if model.isPostingNote {
                        HStack {
                            ProgressView()
                            Text("Post note")
                        }
                    } else {
                        Label("Post note", systemImage: "square.and.pencil")
                    }
                }
                .disabled(!model.canPostNote || model.isPostingNote)
            }

            if model.isLoadingNotes || !model.notes.isEmpty {
                Section("Notes") {
                    if model.isLoadingNotes {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Loading notes")
                                .foregroundStyle(.secondary)
                        }
                    }

                    ForEach(model.notes) { note in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note.content)
                            Text(note.createdAt.noteDate)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button {
                                model.openNote(note)
                            } label: {
                                Label("Open note", systemImage: "link")
                                    .font(.footnote)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if !model.statusMessage.isEmpty {
                Section {
                    Text(model.statusMessage)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Notes")
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await model.refreshTimelineFromPull()
        }
        .onChange(of: model.postCompletionID) { _, _ in
            isNoteEditorFocused = false
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    model.showSecurity()
                } label: {
                    Label("Security", systemImage: "lock.shield")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Button("Done") {
                    isNoteEditorFocused = false
                }
                Spacer()
                Button("Post") {
                    model.postNote()
                }
                .disabled(!model.canPostNote || model.isPostingNote)
            }
        }
    }
}

private struct SecurityView: View {
    @ObservedObject var model: PasskeyPOCViewModel

    var body: some View {
        Form {
            Section {
                Label("Identity backup", systemImage: "lock.shield")
                Text("Your backup phrase can restore this Nostr identity. Keep it private and store it somewhere safe.")
                    .foregroundStyle(.secondary)
            }

            if model.backupMnemonic == nil {
                Section {
                    Button {
                        model.revealBackup()
                    } label: {
                        if model.isWorking {
                            HStack {
                                ProgressView()
                                Text("Reveal backup")
                            }
                        } else {
                            Label("Reveal backup", systemImage: "faceid")
                        }
                    }
                    .disabled(model.isWorking)
                }
            }

            if let backup = model.backupMnemonic {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(backup.backupWords.enumerated()), id: \.offset) { index, word in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(index + 1).")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                                Text(word)
                                    .textSelection(.enabled)
                                Spacer()
                            }
                        }
                    }
                    .font(.system(.body, design: .monospaced))
                }
            }

            if !model.statusMessage.isEmpty {
                Section {
                    Text(model.statusMessage)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Security")
    }
}

private extension String {
    var backupWords: [String] {
        split(separator: " ").map(String.init)
    }
}

private extension Int {
    var noteDate: String {
        Date(timeIntervalSince1970: TimeInterval(self)).formatted(date: .abbreviated, time: .shortened)
    }
}

private extension Color {
    static let appPurple = Color(red: 0x8e / 255, green: 0x30 / 255, blue: 0xeb / 255)
}

#Preview {
    ContentView()
}
