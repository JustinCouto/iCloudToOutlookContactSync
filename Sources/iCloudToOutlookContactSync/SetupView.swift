import AppKit
import SwiftUI

/// Colours taken from the iCloud and Outlook marks.
enum Brand {
    static let iCloudBlue = Color(red: 0.23, green: 0.66, blue: 1.0)      // #3BA9FF
    static let outlookBlue = Color(red: 0.06, green: 0.42, blue: 0.74)    // #0F6CBD
    static let ink = Color(red: 0.05, green: 0.15, blue: 0.27)            // #0D2645
    static let body = Color(red: 0.24, green: 0.31, blue: 0.40)           // #3D4F66
    static let line = Color(red: 0.82, green: 0.88, blue: 0.95)           // #D1E0F2
    static let wash = Color(red: 0.95, green: 0.975, blue: 1.0)           // #F2F9FF
    static let warning = Color(red: 0.72, green: 0.36, blue: 0.0)         // #B85C00
    static let good = Color(red: 0.07, green: 0.53, blue: 0.26)           // #128743
    static let gradient = LinearGradient(colors: [iCloudBlue, outlookBlue], startPoint: .leading, endPoint: .trailing)

    /// The cloud, arrow and envelope artwork shared with the web page.
    static let mark: NSImage? = {
        let bundled = Bundle.main.url(forResource: "brand", withExtension: "svg")
        let local = URL(fileURLWithPath: "docs/brand.svg")
        return [bundled, local].compactMap { $0 }.lazy.compactMap { NSImage(contentsOf: $0) }.first
    }()
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(enabled ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Color.gray.opacity(0.45)))
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(Brand.outlookBlue)
            .underline()
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel

    static let intro = "This app will sync the First Name, Last Name, Email Address, and Avatar of your iCloud Contacts "
        + "to Outlook.com through your locally installed Outlook on your Mac. It is a one-way sync designed to make it "
        + "so your contacts are managed in your iCloud Contacts, but are available to send people email in Outlook for "
        + "the Contacts that have Email Addresses. Only contacts with email addresses are synced. You can also create "
        + "a list of domains or emails you do not want to sync as well. Everything in Outlook is overridden by iCloud "
        + "when this app is used for the account you chose to sync to."

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Brand.line).frame(height: 1)
            content
                .padding(.horizontal, 36)
                .padding(.top, 22)
                .padding(.bottom, 20)
            Rectangle().fill(Brand.line).frame(height: 1)
            footer
        }
        .frame(width: 700)
        .background(Color.white)
        .sheet(isPresented: $model.showingExclusions) { ExclusionSheet(model: model) }
    }

    private var header: some View {
        VStack(spacing: 0) {
            if let mark = Brand.mark {
                Image(nsImage: mark)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 88)
                    .accessibilityLabel("iCloud to Outlook.com")
                    .padding(.bottom, 14)
            }
            Text("iCloud to Outlook.com Personal Email Contact Sync")
                .font(.system(size: 23, weight: .bold))
                .foregroundColor(Brand.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.intro)
                .font(.system(size: 13))
                .foregroundColor(Brand.body)
                .lineSpacing(3.5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            // Two blank lines, then the do-not-sync sentence.
            Spacer().frame(height: 30)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Exclude certain email addresses or domains from syncing.")
                    .foregroundColor(Brand.ink)
                Button(model.exclusions.isEmpty ? "Create a list" : "Edit the list (\(model.exclusions.count))") {
                    model.showingExclusions = true
                }
                .buttonStyle(LinkButtonStyle())
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: .medium))
            if let error = model.exclusionError {
                Notice(text: error, colour: Brand.warning).padding(.top, 8)
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.white, Brand.wash], startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.phase {
            case .checking:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking iCloud and Outlook on this Mac\u{2026}").foregroundColor(Brand.body)
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, minHeight: 90)
            case .problems:
                Text(model.problems.count == 1 ? "One thing to set up first" : "A few things to set up first")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Brand.ink)
                ForEach(model.problems) { ProblemCard(problem: $0) }
            case .done(let summary):
                ResultCard(symbol: "checkmark.circle.fill", colour: Brand.good,
                           title: "Your contacts are in sync",
                           text: summary + " This Mac will now sync them once a day, and you never need to open this "
                               + "app again unless you want to change something.")
            default:
                accountChooser
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var accountChooser: some View {
        Text("What Outlook.com Personal Account would you like to sync your iCloud contacts to?")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(Brand.ink)
            .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 0) {
            ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                if index > 0 { Rectangle().fill(Brand.line).frame(height: 1) }
                AccountRow(account: account, selected: model.selected == account.id) { model.select(account) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Brand.line, lineWidth: 1))
        Text("You can pick one account. Choose a personal Outlook.com account, not a work or school account.")
            .font(.system(size: 12))
            .foregroundColor(Brand.body)

        if case .failed(let message) = model.phase {
            ResultCard(symbol: "exclamationmark.triangle.fill", colour: Brand.warning,
                       title: "The sync did not finish", text: message)
        } else if let error = model.previewError {
            Notice(text: error, colour: Brand.warning)
        } else if let preview = model.preview, let account = model.selectedAccount {
            PreviewCard(preview: preview, accountName: account.name)
        } else if model.selected != nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Working out what will be copied\u{2026}").font(.system(size: 12)).foregroundColor(Brand.body)
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 14) {
            switch model.phase {
            case .working(let text, let fraction):
                VStack(alignment: .leading, spacing: 6) {
                    Text(text).font(.system(size: 12, weight: .medium)).foregroundColor(Brand.ink)
                    if let fraction {
                        ProgressView(value: fraction).tint(Brand.outlookBlue)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(Brand.outlookBlue)
                    }
                }
                .frame(maxWidth: .infinity)
            case .done:
                Text("To reconfigure the app, just run the installer again.")
                    .font(.system(size: 12)).foregroundColor(Brand.body)
                Spacer()
                Button("Change Settings") { model.backToChoosing() }.buttonStyle(LinkButtonStyle())
                    .font(.system(size: 13))
                Button("Done") { NSApp.terminate(nil) }.buttonStyle(PrimaryButtonStyle())
            case .problems, .checking:
                Text("Fix what is listed above, then check again.")
                    .font(.system(size: 12)).foregroundColor(Brand.body)
                    .opacity(model.phase == .problems ? 1 : 0)
                Spacer()
                Button("Check Again") { model.refresh() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.phase == .checking)
            default:
                VStack(alignment: .leading, spacing: 3) {
                    Text("To reconfigure the app, just run the installer again.")
                        .font(.system(size: 12)).foregroundColor(Brand.body)
                    if model.installed {
                        Button("Uninstall from this Mac") { confirmUninstall() }
                            .buttonStyle(LinkButtonStyle()).font(.system(size: 12))
                    }
                }
                Spacer()
                Button(buttonTitle) { confirmAndInstall() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.selected == nil || (model.preview == nil && !model.isFailed))
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 16)
        .frame(minHeight: 66)
        .background(Brand.wash)
    }

    private var buttonTitle: String {
        if model.isFailed { return "Try Again" }
        return model.installed ? "Save and Sync Now" : "Install and Sync Now"
    }

    private func confirmAndInstall() {
        if let question = model.confirmation {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Replace contacts in Outlook with your iCloud contacts?"
            alert.informativeText = question + "\n\nNothing in iCloud is changed."
            alert.addButton(withTitle: "Sync")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        model.installAndSync()
    }

    private func confirmUninstall() {
        let alert = NSAlert()
        alert.messageText = "Uninstall iCloudToOutlookContactSync from this Mac?"
        alert.informativeText = "The daily sync stops and the app is removed. Contacts already copied to Outlook "
            + "stay there, and so does your do-not-sync list in case you install again."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.uninstall()
        let done = NSAlert()
        done.messageText = "iCloudToOutlookContactSync was uninstalled"
        done.informativeText = "You can close this window."
        done.runModal()
        NSApp.terminate(nil)
    }
}

struct AccountRow: View {
    let account: SetupModel.Account
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(selected ? Brand.outlookBlue : Color.gray.opacity(0.6), lineWidth: 1.5)
                        .frame(width: 17, height: 17)
                    if selected { Circle().fill(Brand.outlookBlue).frame(width: 9, height: 9) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name).font(.system(size: 14, weight: .medium)).foregroundColor(Brand.ink)
                    Text(account.contacts == 0 ? "No contacts in this account yet"
                        : "\(SetupModel.count(account.contacts, "contact")) in this account now")
                        .font(.system(size: 12)).foregroundColor(Brand.body)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(selected ? Brand.wash : Color.white.opacity(0.001))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

struct PreviewCard: View {
    let preview: SetupModel.Preview
    let accountName: String

    private var lines: [(String, Color)] {
        var result: [(String, Color)] = []
        result.append(("\(SetupModel.count(preview.toSync, "iCloud contact")) with an email address will be kept in "
            + "\u{201C}\(accountName)\u{201D}. \(preview.leftOut) left out (no email address, or on your do-not-sync list).",
            Brand.ink))
        if preview.adds + preview.updates > 0 || preview.unchanged > 0 {
            result.append(("\(preview.adds) to add, \(preview.updates) to update, \(preview.unchanged) already up to date.",
                           Brand.body))
        }
        if preview.replaces > 0 {
            result.append(("\(SetupModel.count(preview.replaces, "contact")) already in this account will be replaced by "
                + "the iCloud version. Their phone numbers, addresses and notes in Outlook will be removed.",
                Brand.warning))
        }
        if preview.removes > 0 {
            result.append(("\(SetupModel.count(preview.removes, "contact")) copied earlier will be removed from this account.",
                           Brand.warning))
        }
        if preview.untouched > 0 {
            result.append(("\(SetupModel.count(preview.untouched, "other contact")) in this account "
                + "\(preview.untouched == 1 ? "does" : "do") not match an iCloud contact and will be left as "
                + "\(preview.untouched == 1 ? "it is" : "they are").", Brand.body))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.0).font(.system(size: 12)).foregroundColor(line.1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.wash))
    }
}

struct Notice: View {
    let text: String
    let colour: Color
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(colour)
            Text(text).foregroundColor(Brand.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(colour.opacity(0.09)))
    }
}

struct ResultCard: View {
    let symbol: String
    let colour: Color
    let title: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundColor(colour)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Brand.ink)
                Text(text).font(.system(size: 13)).foregroundColor(Brand.body).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(colour.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colour.opacity(0.3), lineWidth: 1))
    }
}

struct ProblemCard: View {
    let problem: SetupModel.Problem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 22)).foregroundColor(Brand.warning)
            VStack(alignment: .leading, spacing: 5) {
                Text(problem.title).font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(problem.text).font(.system(size: 12.5)).foregroundColor(Brand.body).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let title = problem.actionTitle {
                    Button(title) {
                        if let link = problem.actionURL, let url = URL(string: link) { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(LinkButtonStyle())
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Brand.warning.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Brand.warning.opacity(0.28), lineWidth: 1))
    }
}

/// The pop-up for the do-not-sync list: one email address or domain at a time.
struct ExclusionSheet: View {
    @ObservedObject var model: SetupModel
    @State private var entry = ""
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Do-not-sync list").font(.system(size: 17, weight: .bold)).foregroundColor(Brand.ink)
            Text("A contact is not copied to Outlook when any of its email addresses is on this list, or belongs to a "
                + "domain on this list. Upper and lower case do not matter.")
                .font(.system(size: 12.5)).foregroundColor(Brand.body).fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField("someone@example.com or example.com", text: $entry)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let message {
                Text(message).font(.system(size: 12)).foregroundColor(Brand.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(spacing: 0) {
                    if model.exclusions.isEmpty {
                        Text("Nothing is excluded. Every iCloud contact with an email address is copied.")
                            .font(.system(size: 12.5)).foregroundColor(Brand.body)
                            .frame(maxWidth: .infinity, minHeight: 150)
                    }
                    ForEach(model.exclusions, id: \.self) { item in
                        HStack {
                            Image(systemName: item.contains("@") ? "envelope" : "globe")
                                .foregroundColor(Brand.outlookBlue).frame(width: 18)
                            Text(item).font(.system(size: 13)).foregroundColor(Brand.ink)
                            Text(item.contains("@") ? "email address" : "everyone at this domain")
                                .font(.system(size: 11)).foregroundColor(Brand.body)
                            Spacer()
                            Button { model.removeExclusion(item) } label: {
                                Image(systemName: "minus.circle.fill").foregroundColor(.red.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .help("Remove \(item) from the list")
                            .accessibilityLabel("Remove \(item)")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        Rectangle().fill(Brand.line).frame(height: 1)
                    }
                }
            }
            .frame(height: 200)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Brand.line, lineWidth: 1))

            HStack {
                Text("Changes are saved as you make them.").font(.system(size: 12)).foregroundColor(Brand.body)
                Spacer()
                Button("Done") {
                    model.showingExclusions = false
                    if model.phase == .choosing { model.loadPreview() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(Brand.wash)
    }

    private func add() {
        message = model.addExclusion(entry)
        if message == nil { entry = "" }
    }
}
