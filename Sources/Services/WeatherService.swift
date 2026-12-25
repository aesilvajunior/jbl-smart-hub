import Foundation

struct WeatherReport {
    let city: String
    let temperatureC: Double
    let apparentC: Double
    let windKmh: Double
    let description: String

    var spokenSummary: String {
        let temp = Int(round(temperatureC))
        let feels = Int(round(apparentC))
        return "Em \(city) faz \(temp) graus, com sensação de \(feels) graus e \(description)."
    }
}

enum WeatherService {
    private struct GeoResponse: Decodable {
        let results: [GeoResult]?
    }
    private struct GeoResult: Decodable {
        let name: String
        let latitude: Double
        let longitude: Double
    }
    private struct ForecastResponse: Decodable {
        let current: CurrentWeather
    }
    private struct CurrentWeather: Decodable {
        let temperature_2m: Double
        let apparent_temperature: Double
        let wind_speed_10m: Double
        let weather_code: Int
    }

    static func fetchWeather(for city: String) async throws -> WeatherReport {
        let trimmed = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        guard let geoURL = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(query)&count=1&language=pt&format=json") else {
            throw URLError(.badURL)
        }

        let (geoData, _) = try await URLSession.shared.data(from: geoURL)
        let geo = try JSONDecoder().decode(GeoResponse.self, from: geoData)
        guard let place = geo.results?.first else {
            throw NSError(domain: "WeatherService", code: 404, userInfo: [NSLocalizedDescriptionKey: "Cidade não encontrada."])
        }

        let forecastURLString = "https://api.open-meteo.com/v1/forecast?latitude=\(place.latitude)&longitude=\(place.longitude)&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m&timezone=auto"
        guard let forecastURL = URL(string: forecastURLString) else {
            throw URLError(.badURL)
        }

        let (forecastData, _) = try await URLSession.shared.data(from: forecastURL)
        let forecast = try JSONDecoder().decode(ForecastResponse.self, from: forecastData)

        return WeatherReport(
            city: place.name,
            temperatureC: forecast.current.temperature_2m,
            apparentC: forecast.current.apparent_temperature,
            windKmh: forecast.current.wind_speed_10m,
            description: weatherDescription(code: forecast.current.weather_code)
        )
    }

    private static func weatherDescription(code: Int) -> String {
        switch code {
        case 0: return "céu limpo"
        case 1, 2: return "poucas nuvens"
        case 3: return "tempo nublado"
        case 45, 48: return "neblina"
        case 51, 53, 55: return "garoa"
        case 61, 63, 65: return "chuva"
        case 71, 73, 75: return "neve"
        case 80, 81, 82: return "pancadas de chuva"
        case 95, 96, 99: return "tempestade com trovoadas"
        default: return "tempo estável"
        }
    }
}
