import Foundation

public enum RunningUploads {
    /// What to ask before leaving would end them, or nil if none is running.
    public static func question(count: Int) -> (title: String, message: String)? {
        switch count {
        case ..<1:
            return nil
        case 1:
            return (
                "Ein Upload läuft noch",
                "Wenn du jetzt gehst, bricht er ab und die Datei fehlt auf dem Server."
            )
        default:
            return (
                "\(count) Uploads laufen noch",
                "Wenn du jetzt gehst, brechen sie ab und diese Dateien fehlen auf dem Server."
            )
        }
    }
}
