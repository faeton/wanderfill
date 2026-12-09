// The account behind the avatar, signed in (section 11.1). For now: who, and "Forget token".
// The profile view (numbers, Proof, History, Share) comes with the reads.
import SwiftUI

struct AccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var forgetAsked = false
    @State private var forgot = false
    @State private var forgetError: KeychainError?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let problem = model.keychainProblem {
                        Text("The Keychain could not be read, so this app does not know "
                             + "whether you are signed in: \(problem).")
                        Text("If the device was locked, unlock it and try again.")
                            .foregroundStyle(Brand.muted)
                        Button("Try again") { model.loadAccount() }
                    } else if let account = model.account {
                        Text(account.name.isEmpty ? "(no name)" : account.name)
                            .font(.title2.bold()).foregroundStyle(Brand.ink)
                        Text("account \(account.id)").font(.callout.monospaced())
                            .foregroundStyle(Brand.muted)
                        if account.id == 0 && model.reads.isFake {
                            Text("FAKE READS: this account is made up (-fakeReads).")
                                .font(.caption.monospaced()).foregroundStyle(Brand.parcel)
                        }
                        Text("Every plan is bound to this account. The profile, the numbers, "
                             + "Proof, History and Share come in a later build.")
                            .foregroundStyle(Brand.muted)
                        seriesTicksLine
                        placesLine
                    } else if forgot {
                        Text("The token was removed from this device.").bold()
                    }
                    if forgot || model.account != nil || model.keychainProblem != nil {
                        revokeNote
                    }
                    if model.account != nil || model.keychainProblem != nil {
                        Button("Forget token", role: .destructive) { forgetAsked = true }
                            .padding(.top, 8)
                    }
                    if let forgetError {
                        Text("Not removed: \(forgetError).").foregroundStyle(Brand.parcel)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Brand.sheet)
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Forget the token on this device?", isPresented: $forgetAsked,
                                titleVisibility: .visible) {
                Button("Forget token", role: .destructive) { forget() }
            } message: {
                Text("This app loses access. The token stays valid on nomadmania.com.")
            }
        }
        .tint(Brand.river)
    }

    /// When the series ticks were last read whole, and a way to read them all again: a
    /// launch reads only the series whose ticked count changed (TickRefresh).
    @ViewBuilder private var seriesTicksLine: some View {
        if let m = model.marks, m.tickedBySeries != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let full = m.ticksFullAt {
                    Text("Series ticks: every list read \(full.formatted(date: .abbreviated, time: .shortened))"
                         + (m.seriesFromSnapshot.isEmpty ? "."
                            : "; \(m.seriesFromSnapshot.count) kept since, their counts unchanged."))
                        .font(.callout).foregroundStyle(Brand.muted)
                }
                Button("Read every series again") { model.readEverySeriesAgain() }
                    .disabled(model.marksReading == .ticks || model.marksReading == .regions)
            }
            .padding(.top, 4)
        }
    }

    /// Where the groups' object places come from, and a way to make them again.
    @ViewBuilder private var placesLine: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.places.state {
            case .have(let made, let objects, let bundled):
                Text("Object places: \(objects) objects, \(bundled ? "built into this build" : "from NomadMania's map") as of \(made).")
                    .font(.callout).foregroundStyle(Brand.muted)
            case .downloading(let done, let of):
                Text("Object places: \(done) of \(of) map tiles…").font(.callout)
                    .foregroundStyle(Brand.muted)
            case .failed(let why):
                Text("Object places not downloaded: \(why).").font(.callout)
                    .foregroundStyle(Brand.muted)
            case .none:
                Text("Object places: none on this device.").font(.callout)
                    .foregroundStyle(Brand.muted)
            }
            Button("Download object places (about 14 MB)") { model.places.download() }
                .disabled({ if case .downloading = model.places.state { true } else { false } }())
        }
        .padding(.top, 4)
    }

    private var revokeNote: some View {
        Text("Forgetting the token ends this app's access only. The token itself stays valid "
             + "on NomadMania for up to a year: to revoke it, log out on nomadmania.com and "
             + "log in again. Whether that really revokes a token copied out of the site has "
             + "not been measured yet.")
            .font(.footnote).foregroundStyle(Brand.muted)
    }

    private func forget() {
        do {
            try model.tokens.forget()
            if let id = model.account?.id { MarksSnapshot.forget(id) }
            model.marks = nil
            forgetError = nil
            forgot = true
            model.loadAccount()
        } catch {
            forgetError = error
        }
    }
}
