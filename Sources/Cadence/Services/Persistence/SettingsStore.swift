import Foundation
import Observation

/// Persistent app settings backed by the SQLite `settings` table.
/// Every change is written through immediately.
@MainActor
@Observable
final class SettingsStore {
    private(set) var settings: AppSettings
    private let library: LibraryStore
    private let key = "app_settings"

    init(library: LibraryStore) {
        self.library = library
        if let raw = library.loadSetting(key: key),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
    }

    func update(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        if let data = try? JSONEncoder().encode(settings),
           let raw = String(data: data, encoding: .utf8) {
            library.saveSetting(key: key, value: raw)
        }
    }

    func resetToDefaults() {
        update { $0 = AppSettings() }
    }
}
