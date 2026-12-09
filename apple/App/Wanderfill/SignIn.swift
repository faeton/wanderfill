// Signing in (sections 11.1 and 12). Two equal ways in: the site's own login page in a web
// view, or a pasted token. Either way the token is held in memory, `whoami` names its
// account, and only the owner's "yes, this is me" saves it to the Keychain. Every other
// ending (cancel, timeout, no network, a refused token, "not me", a host the view does not
// follow) has its own message, and none of them saves anything.
//
// The token, and anything a script or the server answered while reading it, is never
// printed, logged or shown. Errors from the page's script are dropped unread: an exception
// string can carry the token.
import SwiftUI
import UIKit
import WebKit

enum SignInEnding: Equatable {
    case cancelled
    case timedOut
    case offline
    case refused
    case unavailable
    case failed
    case notMine
    case offHost(String)
    case loadFailed
    case notAToken
    case keychain(KeychainError)

    var message: String {
        switch self {
        case .cancelled: "Sign-in cancelled."
        case .timedOut:
            "The login page was open for 15 minutes without a sign-in, so it was closed."
        case .offline: "There is no connection, so the account could not be checked."
        case .refused:
            "NomadMania refused this token. If you copied it, you may have been logged out "
            + "when you did."
        case .unavailable:
            "This build cannot check an account yet: the reads come in a later build. The "
            + "token was read, and dropped without being kept."
        case .failed: "The account could not be checked."
        case .notMine: "You said this is not your account."
        case .offHost(let host):
            "The login page tried to open \(host), which this app does not follow. A Google, "
            + "Facebook or Apple sign-in is one that does. Paste a token instead."
        case .loadFailed: "The login page did not load. Check the connection and try again."
        case .notAToken: "What was pasted does not look like a token."
        case .keychain(let error): "The token could not be saved to the Keychain: \(error)."
        }
    }
}

@MainActor
@Observable
final class SignInFlow {
    enum Step: Equatable {
        case choose
        case web
        case paste
        case checking
        case confirm(Account)
    }

    var step: Step = .choose
    /// Why the last attempt ended, shown on the first step. Always followed by "Nothing was
    /// saved."
    var ending: SignInEnding?
    /// The full host the web view shows, kept in view at all times.
    var webHost = ""
    let reads: any AccountReads
    let store: TokenStore
    /// The token between `whoami` and the owner's answer. Nowhere else.
    private var held: Token?
    private var checkTask: Task<Void, Never>?

    init(reads: any AccountReads, store: TokenStore) {
        self.reads = reads
        self.store = store
    }

    func end(_ why: SignInEnding) {
        checkTask?.cancel()
        held = nil
        ending = why
        step = .choose
    }

    /// A token from the web view or the pasteboard: ask the server whose it is.
    func received(_ token: Token) {
        held = token
        ending = nil
        step = .checking
        checkTask = Task {
            do throws(ReadFailure) {
                let account = try await reads.whoami(token)
                guard !Task.isCancelled else { return }
                step = .confirm(account)
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case .offline: end(.offline)
                case .refused: end(.refused)
                case .unavailable: end(.unavailable)
                case .failed: end(.failed)
                }
            }
        }
    }

    /// The owner's "yes, this is my account". Returns the account when it was saved.
    func confirmed(_ account: Account) -> Account? {
        guard let token = held else { end(.failed); return nil }
        held = nil
        do {
            try store.save(token, for: account)
            return account
        } catch {
            end(.keychain(error))
            return nil
        }
    }

    /// Reads the pasteboard once, on the owner's press, and clears it if it still holds
    /// what was read (section 12).
    func pasted(_ text: String?, changeCount: Int) {
        guard let text, let token = Token(parsing: text) else { end(.notAToken); return }
        if UIPasteboard.general.changeCount == changeCount { UIPasteboard.general.items = [] }
        received(token)
    }
}

struct SignInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var flow: SignInFlow?

    var body: some View {
        NavigationStack {
            Group {
                if let flow { SignInSteps(flow: flow, done: done) } else { ProgressView() }
            }
            .background(Brand.sheet)
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { flow?.end(.cancelled); dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .onAppear {
            guard flow == nil else { return }
            let made = SignInFlow(reads: model.reads, store: model.tokens)
            #if DEBUG
            // `-show signInWeb` / `signInPaste`: a step at launch, for screenshots.
            switch UserDefaults.standard.string(forKey: "show") {
            case "signInWeb": made.step = .web
            case "signInPaste": made.step = .paste
            default: break
            }
            #endif
            flow = made
        }
    }

    private func done() {
        model.loadAccount()
        dismiss()
    }
}

private struct SignInSteps: View {
    @Bindable var flow: SignInFlow
    let done: () -> Void

    var body: some View {
        switch flow.step {
        case .choose: ChooseStep(flow: flow)
        case .web: WebStep(flow: flow)
        case .paste: PasteStep(flow: flow)
        case .checking:
            VStack(spacing: 12) {
                ProgressView()
                Text("Asking NomadMania whose account this is…").foregroundStyle(Brand.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .confirm(let account): ConfirmStep(flow: flow, account: account, done: done)
        }
    }
}

private struct ChooseStep: View {
    let flow: SignInFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("CONNECT YOUR PROFILE").font(.caption.monospaced().weight(.semibold))
                        .tracking(2).foregroundStyle(Brand.parcel)
                    Text("Sign in to NomadMania").font(.largeTitle.bold())
                        .foregroundStyle(Brand.ink)
                    if let ending = flow.ending {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ending.message)
                            Text("Nothing was saved.").bold()
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Brand.atlas, in: RoundedRectangle(cornerRadius: 12))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        point("An unofficial app, not made by NomadMania.")
                        Divider().padding(.vertical, 10)
                        point("It can write to your public, ranked profile, and only a plan "
                              + "you have read and approved.")
                        Divider().padding(.vertical, 10)
                        point("NomadMania may suspend accounts at its discretion. That risk "
                              + "is yours.")
                    }
                    .padding(16)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Brand.contour))
                }
            }
            // Equal buttons, neither preselected (R9).
            Button { flow.ending = nil; flow.step = .web } label: {
                Text("Sign in on nomadmania.com").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.contour, lineWidth: 1.5))
            Button { flow.ending = nil; flow.step = .paste } label: {
                Text("Paste a token").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.contour, lineWidth: 1.5))
            Text("The site's login page opens inside this app, so you are trusting the app "
                 + "with it. Only the session token is read, after you sign in, and kept in "
                 + "this device's Keychain once you confirm the account. Your password is "
                 + "never stored. Signed in to the site with Google or Apple? Paste a token.")
                .font(.footnote).foregroundStyle(Brand.muted)
        }
        .padding(20)
        .foregroundStyle(Brand.ink)
        .tint(Brand.ink)
    }

    private func point(_ text: String) -> some View {
        Text(text).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PasteStep: View {
    let flow: SignInFlow
    @State private var copied = false
    static let snippet = "copy(localStorage.getItem('token'))"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("On a computer, signed in on nomadmania.com, open the browser's console "
                     + "and run:")
                HStack(spacing: 8) {
                    Text(Self.snippet)
                        .font(.callout.monospaced()).lineLimit(1).minimumScaleFactor(0.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Copies the line, not a token: with Universal Clipboard it reaches the
                    // computer's console.
                    Button {
                        UIPasteboard.general.string = Self.snippet
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(copied ? "Copied" : "Copy the line")
                }
                .padding(.leading, 10)
                .background(Brand.atlas, in: RoundedRectangle(cornerRadius: 8))
                Text("That copies the token without showing it. With the same Apple Account "
                     + "on both, the clipboard reaches this device. Then press Paste. The "
                     + "clipboard is read once, when you press it, and cleared afterwards.")
                    .foregroundStyle(Brand.muted)
                PasteButton(payloadType: String.self) { strings in
                    let first = strings.first
                    Task { @MainActor in
                        flow.pasted(first, changeCount: UIPasteboard.general.changeCount)
                    }
                }
                .frame(maxWidth: .infinity)
                Button("Back") { flow.step = .choose }
            }
            .padding(20)
        }
        .tint(Brand.river)
    }
}

private struct ConfirmStep: View {
    let flow: SignInFlow
    let account: Account
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("NomadMania says this token belongs to:").foregroundStyle(Brand.muted)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.name.isEmpty ? "(no name)" : account.name)
                    .font(.title2.bold()).foregroundStyle(Brand.ink)
                Text("account \(account.id)").font(.callout.monospaced())
                    .foregroundStyle(Brand.muted)
                if flow.reads.isFake {
                    Text("FAKE READS: this account is made up (-fakeReads).")
                        .font(.caption.monospaced()).foregroundStyle(Brand.parcel)
                }
            }
            Text("Is this you? Every plan is bound to this account.")
            // Equal answers, neither preselected (R9).
            HStack(spacing: 12) {
                Button { if flow.confirmed(account) != nil { done() } } label: {
                    Text("Yes, this is me").frame(maxWidth: .infinity, minHeight: 44)
                }
                Button { flow.end(.notMine) } label: {
                    Text("No").frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.bordered)
            Spacer()
        }
        .padding(20)
        .tint(Brand.river)
    }
}

// MARK: the web view

private struct WebStep: View {
    @Bindable var flow: SignInFlow

    var body: some View {
        VStack(spacing: 0) {
            // The full host, always in view (section 12).
            HStack(spacing: 6) {
                Image(systemName: flow.webHost.isEmpty ? "globe" : "lock.fill")
                    .font(.caption)
                Text(flow.webHost.isEmpty ? "loading…" : flow.webHost)
                    .font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 8)
                Button("Paste instead") { flow.end(.cancelled); flow.step = .paste }
                    .font(.callout)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Brand.atlas)
            Divider()
            LoginWebView(
                onHost: { flow.webHost = $0 },
                onToken: { flow.received($0) },
                onEnd: { flow.end($0) })
        }
        .tint(Brand.river)
    }
}

/// The site's login page in a non-persistent web view. Nothing is injected into the page;
/// the only script run is one `localStorage.getItem('token')`, in the page's own content
/// world, in the main frame, and only while the main frame is exactly an allowed https
/// origin. It runs after every main-frame load and once a second while the page is open:
/// the login form is drawn by the page's script and can sign in without a navigation.
private struct LoginWebView: UIViewRepresentable {
    let onHost: @MainActor (String) -> Void
    let onToken: @MainActor (Token) -> Void
    let onEnd: @MainActor (SignInEnding) -> Void

    static let limit: Duration = .seconds(15 * 60)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // A fresh store each attempt: nothing of the site's session outlives the sheet, and
        // nothing of Safari's is seen.
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        context.coordinator.watch(web)
        web.load(URLRequest(url: LoginHosts.start))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: LoginWebView
        private var poll: Task<Void, Never>?
        private var urlWatch: NSKeyValueObservation?
        private var finished = false

        init(_ parent: LoginWebView) { self.parent = parent }

        func watch(_ web: WKWebView) {
            urlWatch = web.observe(\.url, options: [.initial, .new]) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    self?.parent.onHost(web.url?.host(percentEncoded: false) ?? "")
                }
            }
            poll = Task { [weak self, weak web] in
                let deadline = ContinuousClock.now + LoginWebView.limit
                while !Task.isCancelled {
                    guard let self, let web else { return }
                    if ContinuousClock.now >= deadline { self.finish(.timedOut); return }
                    await self.readToken(web)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }

        func stop() {
            finished = true
            poll?.cancel()
            urlWatch?.invalidate()
        }

        private func finish(_ ending: SignInEnding) {
            guard !finished else { return }
            stop()
            parent.onEnd(ending)
        }

        private func readToken(_ web: WKWebView) async {
            guard !finished, LoginHosts.isTokenOrigin(web.url) else { return }
            // The result and any error are dropped unread when they are not a token.
            let value = try? await web.callAsyncJavaScript(
                "return window.localStorage.getItem('token');", contentWorld: .page)
            guard !finished, LoginHosts.isTokenOrigin(web.url),
                  let text = value as? String, let token = Token(parsing: text)
            else { return }
            stop()
            parent.onToken(token)
        }

        private func refuse(_ url: URL?) {
            finish(.offHost(url?.host(percentEncoded: false) ?? url?.scheme ?? "another page"))
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction)
            async -> WKNavigationActionPolicy {
            let url = action.request.url
            guard let frame = action.targetFrame else {
                // A link to a new window: shown here if it is an allowed page, else refused.
                if LoginHosts.mainFrameMayLoad(url) { web.load(action.request) } else { refuse(url) }
                return .cancel
            }
            if frame.isMainFrame && !LoginHosts.mainFrameMayLoad(url) {
                refuse(url)
                return .cancel
            }
            return .allow
        }

        func webView(_ web: WKWebView,
                     didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            if !LoginHosts.mainFrameMayLoad(web.url) {
                web.stopLoading()
                refuse(web.url)
            }
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            Task { await readToken(web) }
        }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: any Error) {
            // A navigation this view cancelled itself is not a failure of the page.
            if (error as NSError).code == NSURLErrorCancelled { return }
            if (error as NSError).domain == "WebKitErrorDomain" { return }
            finish(.loadFailed)
        }

        /// `window.open`: no second window. An allowed page opens here; any other is refused.
        func webView(_ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures)
            -> WKWebView? {
            if LoginHosts.mainFrameMayLoad(action.request.url) {
                web.load(action.request)
            } else {
                refuse(action.request.url)
            }
            return nil
        }
    }
}
