import StoreKit
import SwiftUI

/// The first conversions are free, then one purchase unlocks the app for good.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    static let product = "io.github.deisterpixel.pianodrop.unlimited"
    static let free = 10
    private static let usedKey = "conversionsUsed", unlockedKey = "unlimitedUnlocked"

    @Published private(set) var used = UserDefaults.standard.integer(forKey: usedKey)
    /// Remembered, so that a file opened right after the start does not meet the offer. `verify` corrects it.
    @Published private(set) var unlocked = UserDefaults.standard.bool(forKey: unlockedKey)
    @Published private(set) var price: String?
    @Published private(set) var busy = false
    @Published private(set) var note: String?
    /// Whether the window shows the offer.
    @Published var offering = false
    private var item: Product?
    private var waiting: [URL] = []

    var left: Int { max(Self.free - used, 0) }
    var allowance: String { left == 1 ? "1 free conversion left" : "\(left) of \(Self.free) free conversions left" }

    func start() {
        Task {
            // Purchases made elsewhere, approved later or refunded.
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await verify()
            }
        }
        Task { await verify(); await load() }
    }

    /// Counts a conversion that worked.
    func count() {
        guard !unlocked else { return }
        used += 1
        UserDefaults.standard.set(used, forKey: Self.usedKey)
    }

    /// Shows the offer. The files are converted once the purchase is made.
    func offer(for files: [URL] = []) {
        waiting += files
        note = nil
        offering = true
        Task { await load() }
    }

    /// The offer was closed, with or without a purchase.
    func answered() {
        let files = waiting
        waiting = []
        if unlocked { Converter.shared.add(files) }
    }

    func load() async {
        guard item == nil else { return }
        item = try? await Product.products(for: [Self.product]).first
        price = item?.displayPrice
    }

    private func verify() async {
        var owned = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == Self.product, transaction.revocationDate == nil { owned = true }
        }
        unlocked = owned
        UserDefaults.standard.set(owned, forKey: Self.unlockedKey)
        if owned { offering = false }
    }

    func buy() async {
        busy = true
        note = nil
        defer { busy = false }
        await load()
        guard let item else { note = "The App Store can’t be reached. Please try again later."; return }
        do {
            switch try await item.purchase() {
            case .success(.verified(let transaction)): await transaction.finish(); await verify()
            case .success(.unverified): note = "The purchase could not be verified."
            case .pending: note = "The purchase is waiting for approval. The app unlocks by itself once it is approved."
            case .userCancelled: break
            @unknown default: break
            }
        } catch { note = error.localizedDescription }
    }

    func restore() async {
        busy = true
        note = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await verify()
            if !unlocked { note = "No earlier purchase was found for this Apple Account." }
        } catch StoreKitError.userCancelled {
        } catch { note = error.localizedDescription }
    }
}

/// What the purchase brings, shown when the free conversions are used up.
struct Offer: View {
    @ObservedObject private var store = Store.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
            Text("Piano Drop Unlimited").font(.system(size: 22, weight: .heavy))
            Text(store.left == 0 ? "You have used your \(Store.free) free conversions." : "You have \(store.allowance).")
                .foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 8) {
                line("Convert and record as many pieces as you like")
                line("Pay once, no subscription")
                line("Your pieces stay open and can be saved either way")
            }
            if let note = store.note {
                Text(note).font(.system(size: 12)).foregroundStyle(Palette.peach).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Button { Task { await store.buy() } } label: {
                Text(store.price.map { "Unlock for \($0)" } ?? "Unlock").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButton()).keyboardShortcut(.defaultAction)
            HStack {
                Button("Restore Purchase") { Task { await store.restore() } }
                Spacer()
                Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.plain).foregroundStyle(Palette.muted)
        }
        .font(.system(size: 13))
        .disabled(store.busy)
        .padding(26).frame(width: 360)
        .foregroundStyle(Palette.text).background(Palette.panel)
        .preferredColorScheme(.dark)
    }

    private func line(_ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Palette.teal) }
    }
}

struct AcknowledgementsButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("Acknowledgements") { openWindow(id: "licenses") } }
}

/// The licenses of everything inside the app, collected by build.sh.
struct Acknowledgements: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.textContainerInset = NSSize(width: 16, height: 16)
        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.string = Bundle.main.url(forResource: "Licenses", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {}
}
