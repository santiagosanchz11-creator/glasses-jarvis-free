import EventKit
import Foundation
import GafasCore

/// Recordatorios y calendario del iPhone.
@MainActor
final class PhoneActions {
    enum Failure: LocalizedError {
        case remindersNotAllowed, calendarNotAllowed, noDefaultList

        var errorDescription: String? {
            switch self {
            case .remindersNotAllowed: "La persona no ha dado permiso para usar Recordatorios. Se activa en Ajustes del iPhone."
            case .calendarNotAllowed: "La persona no ha dado permiso para usar el calendario. Se activa en Ajustes del iPhone."
            case .noDefaultList: "El iPhone no tiene una lista o un calendario predeterminado donde guardar."
            }
        }
    }

    private let store = EKEventStore()

    /// Pide ambos permisos de una vez, para que el aviso no salga con el teléfono en el bolsillo.
    func requestAccess() async {
        _ = try? await store.requestFullAccessToReminders()
        _ = try? await store.requestFullAccessToEvents()
    }

    func createReminder(title: String, due: Date?) async throws -> String {
        guard try await store.requestFullAccessToReminders() else { throw Failure.remindersNotAllowed }
        guard let list = store.defaultCalendarForNewReminders() else { throw Failure.noDefaultList }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        try store.save(reminder, commit: true)
        let when = due.map { "para \(LocalTime.format($0, timeZone: .current))" } ?? "sin fecha"
        return "Recordatorio guardado: \(title), \(when)."
    }

    func createEvent(title: String, start: Date, minutes: Int) async throws -> String {
        guard try await store.requestFullAccessToEvents() else { throw Failure.calendarNotAllowed }
        guard let calendar = store.defaultCalendarForNewEvents else { throw Failure.noDefaultList }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.calendar = calendar
        event.startDate = start
        event.endDate = start.addingTimeInterval(TimeInterval(minutes * 60))
        try store.save(event, span: .thisEvent)
        return "Evento guardado: \(title), \(LocalTime.format(start, timeZone: .current)), \(minutes) minutos."
    }

    func listEvents(from start: Date, days: Int) async throws -> String {
        guard try await store.requestFullAccessToEvents() else { throw Failure.calendarNotAllowed }
        let end = Calendar.current.date(byAdding: .day, value: days, to: start) ?? start
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        guard !events.isEmpty else { return "No hay eventos en ese periodo." }
        let shown = events.sorted { $0.startDate < $1.startDate }.prefix(40).map { event in
            let time = LocalTime.format(event.startDate, timeZone: .current)
            let place = event.location.map { $0.isEmpty ? "" : " en \($0)" } ?? ""
            return "\(time)\(event.isAllDay ? " (todo el día)" : ""): \(event.title ?? "Sin título")\(place)"
        }
        let omitted = events.count > shown.count ? "\n(Hay \(events.count - shown.count) más.)" : ""
        return shown.joined(separator: "\n") + omitted
    }
}
