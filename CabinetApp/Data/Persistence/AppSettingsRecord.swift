import Foundation
import SwiftData

@Model
final class AppSettingsRecord {
    var id: UUID
    var settingsData: Data

    init(settings: AppSettings) {
        self.id = UUID()
        self.settingsData = (try? JSONEncoder().encode(settings)) ?? Data()
    }

    var entity: AppSettings {
        (try? JSONDecoder().decode(AppSettings.self, from: settingsData)) ?? AppSettings(config: DiscussionConfig())
    }

    func update(from settings: AppSettings) {
        self.settingsData = (try? JSONEncoder().encode(settings)) ?? Data()
    }
}
