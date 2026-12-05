import Foundation

/// Configuração do pedal de sustain (lembrada entre aberturas). Pode ser lida da thread do MIDI.
final class PedalConfig {
    private let lock = NSLock()
    private var storedController = 64
    private var storedInverted = false
    private let key = "pedal.settings"

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: key) {
            storedController = (saved["controller"] as? Int) ?? 64
            storedInverted = (saved["inverted"] as? Bool) ?? false
        }
    }

    /// Número do controle MIDI (CC) que o pedal envia. O padrão do sustain é 64.
    var controller: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedController
        }
        set {
            lock.lock()
            storedController = max(0, min(127, newValue))
            let c = storedController
            let i = storedInverted
            lock.unlock()
            persist(c, i)
        }
    }

    /// Pedais com polaridade invertida enviam "pisado" como 0 e "solto" como 127.
    var inverted: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedInverted
        }
        set {
            lock.lock()
            storedInverted = newValue
            let c = storedController
            let i = storedInverted
            lock.unlock()
            persist(c, i)
        }
    }

    private func persist(_ controller: Int, _ inverted: Bool) {
        UserDefaults.standard.set(["controller": controller, "inverted": inverted], forKey: key)
    }
}
