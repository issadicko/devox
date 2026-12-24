import AppKit
import Combine
import DevoxCore

/// Colle une série de copies, une par pression du raccourci.
@MainActor
final class SeriesController: ObservableObject {
    @Published private(set) var series = PasteSeries()
    private let clipboard: ClipboardService
    /// Pressions du raccourci pas encore traitées.
    private var pending = 0
    private var isRunning = false

    init(clipboard: ClipboardService) {
        self.clipboard = clipboard
        clipboard.onCapture = { [weak self] item in
            guard let self, series.isCollecting else { return }
            series.collect(item)
            Toast.shared.show("\(series.items.count) dans la série", symbol: "square.stack.3d.up.fill")
        }
    }

    func toggleCollecting() {
        if series.isCollecting {
            series.stopCollecting()
            let count = series.items.count
            Toast.shared.show(count == 0 ? "Série vide" : "Série prête : \(count) à coller avec \(Preferences.shared.nextShortcut.label)", symbol: "square.stack.3d.up.fill")
        } else if Preferences.shared.isPaused {
            Toast.shared.show("L'enregistrement est en pause", symbol: "pause.circle.fill")
        } else {
            series.startCollecting()
            Toast.shared.show("Série commencée : copie tes valeurs", symbol: "square.stack.3d.up.fill")
        }
    }

    func toggle(_ item: ClipItem) { series.toggle(item) }
    func clear() { series.clear() }

    func pasteNext() {
        guard series.isActive, !series.items.isEmpty else {
            Toast.shared.show("Aucune série. Commence avec \(Preferences.shared.seriesShortcut.label)", symbol: "square.stack.3d.up.slash")
            return
        }
        pending += 1
        guard !isRunning else { return }
        isRunning = true
        Task {
            while pending > 0 {
                pending -= 1
                await pasteOne()
            }
            isRunning = false
        }
    }

    private func pasteOne() async {
        let pastes = Preferences.shared.pastesDirectly && ClipboardService.canPaste
        if pastes { await ClipboardService.waitForModifierRelease() }
        guard let item = series.next() else { pending = 0; return }
        clipboard.restore(item, movesToTop: false)
        let progress = "\(series.position)/\(series.items.count)"
        if pastes {
            ClipboardService.sendPaste()
            // L'app active lit le presse-papiers après avoir reçu ⌘V. L'écraser trop tôt collerait la valeur suivante.
            try? await Task.sleep(for: .milliseconds(250))
            Toast.shared.show(series.remaining == 0 ? "Série terminée" : progress)
        } else {
            Toast.shared.show(progress + " copié. Colle avec ⌘V.")
        }
    }
}
