import Foundation

/// Configurações de áudio escolhidas pelo usuário (lembradas entre aberturas do app).
struct AudioSettings: Codable, Equatable {
    var deviceUID: String? = nil     // nil = padrão do sistema
    var sampleRate: Double? = nil    // nil = manter a taxa atual da placa
    var bitDepth: Int? = nil         // nil = manter os bits atuais da placa
    var bufferFrames: Int = 256      // menor = menos atraso (e mais risco de estalos)
}

enum AudioSettingsStore {
    private static let key = "audio.settings"

    static func load() -> AudioSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(AudioSettings.self, from: data) else {
            return AudioSettings()
        }
        return settings
    }

    static func save(_ settings: AudioSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
