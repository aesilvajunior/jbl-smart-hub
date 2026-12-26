import Foundation
import SwiftUI

enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case gemini = "gemini"
    case openai = "openai"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openai: return "OpenAI (GPT)"
        }
    }

    var defaultModel: String {
        switch self {
        case .gemini: return "gemini-2.5-flash"
        case .openai: return "gpt-4o-mini"
        }
    }
}

enum ActivationMode: String, CaseIterable, Identifiable, Codable {
    case hybrid = "hybrid"
    case wakeWordOnly = "wakeWordOnly"
    case buttonOnly = "buttonOnly"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hybrid: return "Híbrido (Palavra + Botão JBL)"
        case .wakeWordOnly: return "Apenas Palavra de Ativação"
        case .buttonOnly: return "Apenas Botão da JBL (A2DP HD)"
        }
    }
}

struct CustomWebhook: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var url: String
    var method: String = "POST"
    var body: String = ""
}

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let role: Role
    let text: String
    let timestamp: Date = Date()
    var toolSummary: String? = nil

    enum Role {
        case user
        case assistant
        case system
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var aiProvider: AIProvider {
        didSet { defaults.set(aiProvider.rawValue, forKey: "aiProvider") }
    }
    @Published var aiModel: String {
        didSet { defaults.set(aiModel, forKey: "aiModel") }
    }
    @Published var liveModel: String {
        didSet { defaults.set(liveModel, forKey: "liveModel") }
    }
    @Published var liveVoice: String {
        didSet { defaults.set(liveVoice, forKey: "liveVoice") }
    }
    @Published var audioMode: String {
        didSet { defaults.set(audioMode, forKey: "audioMode") }
    }
    @Published var themePreference: String {
        didSet { defaults.set(themePreference, forKey: "themePreference") }
    }
    @Published var geminiAPIKey: String {
        didSet { KeychainHelper.save(geminiAPIKey, forKey: "geminiAPIKey") }
    }
    @Published var openAIAPIKey: String {
        didSet { KeychainHelper.save(openAIAPIKey, forKey: "openAIAPIKey") }
    }
    @Published var activationMode: ActivationMode {
        didSet { defaults.set(activationMode.rawValue, forKey: "activationMode") }
    }
    @Published var wakeWordsRaw: String {
        didSet { defaults.set(wakeWordsRaw, forKey: "wakeWordsRaw") }
    }
    @Published var preferBluetoothMic: Bool {
        didSet { defaults.set(preferBluetoothMic, forKey: "preferBluetoothMic") }
    }
    @Published var keepScreenAwake: Bool {
        didSet { defaults.set(keepScreenAwake, forKey: "keepScreenAwake") }
    }
    @Published var backgroundKeepAlive: Bool {
        didSet { defaults.set(backgroundKeepAlive, forKey: "backgroundKeepAlive") }
    }
    @Published var speechLocale: String {
        didSet { defaults.set(speechLocale, forKey: "speechLocale") }
    }
    @Published var defaultCity: String {
        didSet { defaults.set(defaultCity, forKey: "defaultCity") }
    }
    @Published var homeAssistantURL: String {
        didSet { defaults.set(homeAssistantURL, forKey: "homeAssistantURL") }
    }
    @Published var homeAssistantToken: String {
        didSet { KeychainHelper.save(homeAssistantToken, forKey: "homeAssistantToken") }
    }
    @Published var customWebhooks: [CustomWebhook] {
        didSet {
            if let data = try? JSONEncoder().encode(customWebhooks) {
                defaults.set(data, forKey: "customWebhooks")
            }
        }
    }

    var wakeWords: [String] {
        wakeWordsRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    var activeAPIKey: String {
        switch aiProvider {
        case .gemini: return geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .openai: return openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var isHomeAssistantConfigured: Bool {
        !homeAssistantURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !homeAssistantToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init() {
        let savedProvider = defaults.string(forKey: "aiProvider").flatMap(AIProvider.init(rawValue:)) ?? .gemini
        self.aiProvider = savedProvider
        self.aiModel = defaults.string(forKey: "aiModel") ?? savedProvider.defaultModel
        self.liveModel = defaults.string(forKey: "liveModel") ?? "gemini-2.5-flash-native-audio-preview-12-2025"
        self.liveVoice = defaults.string(forKey: "liveVoice") ?? "Aoede"
        self.audioMode = defaults.string(forKey: "audioMode") ?? "hd"
        self.themePreference = defaults.string(forKey: "themePreference") ?? "auto"
        self.geminiAPIKey = KeychainHelper.load(forKey: "geminiAPIKey")
        self.openAIAPIKey = KeychainHelper.load(forKey: "openAIAPIKey")
        self.activationMode = defaults.string(forKey: "activationMode").flatMap(ActivationMode.init(rawValue:)) ?? .hybrid
        self.wakeWordsRaw = defaults.string(forKey: "wakeWordsRaw") ?? "ei jbl, ok jbl, jarvis, alexa"
        self.preferBluetoothMic = defaults.object(forKey: "preferBluetoothMic") as? Bool ?? true
        self.keepScreenAwake = defaults.object(forKey: "keepScreenAwake") as? Bool ?? true
        self.backgroundKeepAlive = defaults.object(forKey: "backgroundKeepAlive") as? Bool ?? true
        self.speechLocale = defaults.string(forKey: "speechLocale") ?? "pt-BR"
        self.defaultCity = defaults.string(forKey: "defaultCity") ?? "São Paulo"
        self.homeAssistantURL = defaults.string(forKey: "homeAssistantURL") ?? ""
        self.homeAssistantToken = KeychainHelper.load(forKey: "homeAssistantToken")

        if let data = defaults.data(forKey: "customWebhooks"),
           let decoded = try? JSONDecoder().decode([CustomWebhook].self, from: data) {
            self.customWebhooks = decoded
        } else {
            self.customWebhooks = []
        }
    }
}
