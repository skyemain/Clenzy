import AppKit
import SwiftUI

struct AccessGuideView: View {
    @ObservedObject var model: MainViewModel
    var embedded = false
    var finishIntroduction: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(finishIntroduction == nil ? "Cleaning access" : "Set up Clenzy’s access").font(.title2.weight(.semibold))
                    Text("Check which folders Clenzy can read for cleanup, storage scans and privacy tools. You can return here from Settings → Cleaning access.")
                        .font(.body).foregroundStyle(OpsTheme.secondary)
                    VStack(alignment: .leading, spacing: 12) {
                        step("1", "Check folder access", "macOS may ask you to allow access to personal folders during the check.")
                        Button(model.checkingPermissions ? "Checking…" : model.permissionChecks.isEmpty ? "Check access" : "Recheck access") {
                            Task { await model.recheckPermissions() }
                        }.buttonStyle(.borderedProminent).tint(OpsTheme.mintDeep)
                        Divider()
                        step("2", "Allow blocked locations", "Use Choose folder beside a denied location. For protected browser data or Trash, enable this copy of Clenzy under Full Disk Access in System Settings.")
                        HStack {
                            Button("Open Full Disk Access") { PermissionService.openPrivacySettings() }
                            Button("Show this app in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        }
                        Divider()
                        step("3", "Recheck after changes", "After changing Full Disk Access, restart Clenzy to check the new permissions.")
                        Button("Restart Clenzy") { model.restartAfterAccessChange() }
                    }.frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard())
                    Text("Running copy: \(Bundle.main.bundleURL.path)")
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(OpsTheme.secondary).textSelection(.enabled)
                    if !model.accessMessage.isEmpty {
                        Text(model.accessMessage).font(.system(size: 12)).foregroundStyle(OpsTheme.mint).textSelection(.enabled)
                    }
                    Text("Folder checks list names only. A readable folder may still contain locked or protected files; deletion is checked separately.")
                        .font(.caption).foregroundStyle(OpsTheme.secondary)
                    ForEach(model.permissionChecks) { item in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.system(size: 12, weight: .medium))
                                Text(item.path).font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(OpsTheme.secondary).textSelection(.enabled)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(item.access.rawValue).font(.system(size: 11))
                                    .foregroundStyle(item.access == .blocked || item.access == .unknown ? OpsTheme.amber : OpsTheme.secondary)
                                if item.access == .blocked || item.access == .unknown {
                                    Button("Choose folder…") { model.grantFolderAccess(item) }
                                        .buttonStyle(.bordered).disabled(model.grantingAccess || model.checkingPermissions)
                                }
                            }
                        }
                        if item.access == .blocked || item.access == .unknown {
                            Text(item.detail).font(.system(size: 10)).foregroundStyle(OpsTheme.amber).textSelection(.enabled)
                        }
                        Divider()
                    }
                    DisclosureGroup("Full Disk Access, Safari and reinstall help") {
                        VStack(alignment: .leading, spacing: 12) {
                            step("1", "Install from the new DMG", "Quit Clenzy, drag the new app from the DMG to Applications and choose Replace in Finder. Eject the DMG and open Clenzy from Applications. Complete the first-launch guide, then continue to Quick Clean.")
                            step("2", "Allow the installed copy", "In System Settings → Privacy & Security → Full Disk Access, remove an older Clenzy entry, add Applications → Clenzy and enable it. Quit and reopen Clenzy, then Recheck. These builds are ad-hoc signed; grants may need renewal after updates.")
                            step("3", "For Safari", "Quit Safari with ⌘Q before cleaning. Allow the macOS prompt for Safari’s app data if you want its cache cleaned. Only the two cache folders above are targets, not cookies or history.")
                            Text("An EPERM error can come from privacy or other macOS protection; EACCES points to file permissions or ACLs. A folder-picker grant cannot override every macOS protection. Do not change ownership, disable SIP or modify the privacy database. Manual Clean permanently deletes eligible Trash files. Login cleans leave Trash alone.")
                                .font(.caption).foregroundStyle(OpsTheme.secondary)
                        }.padding(.top, 8)
                    }
                }
            }
            Button(finishIntroduction == nil ? "Done" : "Continue to Quick Clean") {
                if let finishIntroduction { finishIntroduction() } else { model.closeAccessGuide() }
            }
                .buttonStyle(.borderedProminent).tint(OpsTheme.mintDeep)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClenzyBackground()).foregroundStyle(OpsTheme.text)
    }

    private func step(_ number: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(OpsTheme.mint).frame(width: 22)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(text).font(.system(size: 12)).foregroundStyle(OpsTheme.secondary)
            }
        }
    }
}
