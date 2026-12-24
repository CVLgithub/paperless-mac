import AppKit
import PaperlessCore

/// The part of the demo run that brings files into the upload dialog. All contents are made up, and the
/// clipboard of the user is not touched.
extension FileImporter {
    func demoSteps(
        in window: NSWindow, showLogin: @escaping () -> Void,
        check: @escaping (String, Bool, String) -> Void,
        capture: @escaping (NSWindow?, String) -> Void,
        press: @escaping (UInt16, String, NSWindow?) -> Void
    ) -> [() -> Void] {
        let manager = FileManager.default, clipboard = NSPasteboard.withUniqueName()
        let folder = manager.temporaryDirectory
            .appendingPathComponent("paperless-demo-" + UUID().uuidString, isDirectory: true)
        let contents = [
            ("Vorlesung 3.pdf", "%PDF-1.4"), ("Notizen.txt", "Frei erfunden"), ("Programm.zip", "PK"), ("Leer.pdf", "")
        ]
        var temporary: [URL] = []
        var typed = PostDocumentFields(title: "Mitschrift", created: "2024-03-07")

        func put(_ data: Data?, as type: NSPasteboard.PasteboardType) {
            clipboard.clearContents()
            clipboard.setData(data ?? Data(), forType: type)
        }
        /// Like a screenshot.
        func picture() -> Data? {
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )?.tiffRepresentation
        }
        func takesScans() -> Bool { window.validRequestor(forSendType: nil, returnType: .pdf) != nil }

        return [
            {
                window.appearance = NSAppearance(named: .aqua)
                window.setContentSize(NSSize(width: 960, height: 620))
                let semester = folder.appendingPathComponent("Semester", isDirectory: true)
                try? manager.createDirectory(at: semester, withIntermediateDirectories: true)
                let files = contents.map { folder.appendingPathComponent($0.0) }
                for (file, content) in zip(files, contents) { try? Data(content.1.utf8).write(to: file) }
                check("an iPhone may scan", takesScans(), "")
                showLogin()
                clipboard.clearContents()
                clipboard.writeObjects((files + [semester]).map { $0 as NSURL })
                self.uploadToPaperless(clipboard, userData: nil, error: nil)
            },
            {
                check("files wait for the login", self.dialog == nil && self.inbox.waitingCount == 2, "\(self.inbox.waitingCount)")
                check("no scan during the login", !takesScans(), "")
                press(53, "\u{1b}", window.attachedSheet)
            },
            {
                let shown = self.dialog?.demoState
                check("files from the Finder", shown?.names == ["Vorlesung 3.pdf", "Notizen.txt"], "\(String(describing: shown))")
                check("what is left out", ["„Semester“", "„Programm.zip“", "„Leer.pdf“"].allSatisfy {
                    shown?.message?.contains($0) == true
                }, "\(shown?.message ?? "nothing")")
                check("import dialog", shown?.isTidy == true && window.attachedSheet === self.dialog?.window, "")
                capture(self.dialog?.window, "46-import-light.png")
                put(picture(), as: .tiff)
                check("clipboard", self.canPaste(from: clipboard), "")
                // The same picture twice.
                self.paste(from: clipboard)
                self.paste(from: clipboard)
            },
            {
                let shown = self.dialog?.demoState
                let name = shown?.names.last ?? ""
                check("picture from the clipboard", shown?.names.count == 3 && name.hasPrefix("Bild ") && name.hasSuffix(".png"), "\(String(describing: shown))")
                put(Data("%PDF-1.4".utf8), as: .pdf)
                check("scan arrives", self.readSelection(from: clipboard), "")
                self.dialog?.window?.appearance = NSAppearance(named: .darkAqua)
            },
            {
                let shown = self.dialog?.demoState
                let name = shown?.names.last ?? ""
                check("scan", shown?.names.count == 4 && name.hasPrefix("Scan ") && name.hasSuffix(".pdf"), "\(String(describing: shown))")
                temporary = shown?.temporary ?? []
                check("files of the app", temporary.count == 2 && temporary.allSatisfy { manager.fileExists(atPath: $0.path) }, "\(temporary)")
                capture(self.dialog?.window, "46b-import-dark.png")
                press(53, "\u{1b}", self.dialog?.window)
            },
            {
                let question = self.dialog?.window?.attachedSheet
                check("question before a scan is lost", question != nil, "")
                capture(question, "46c-import-question.png")
                press(53, "\u{1b}", question)
            },
            {
                check("nothing is lost by going back", self.dialog?.demoState.names.count == 4 && self.dialog?.window?.attachedSheet == nil, "")
                press(36, "\r", self.dialog?.window)
            },
            {}, {}, {},
            {
                check("import dialog closes", window.attachedSheet == nil && self.dialog?.isShown != true && self.inbox.isEmpty, "")
                check("files of the app are gone", temporary.allSatisfy {
                    !manager.fileExists(atPath: $0.deletingLastPathComponent().path)
                }, "\(temporary)")
                check("files of the user stay", contents.allSatisfy {
                    manager.fileExists(atPath: folder.appendingPathComponent($0.0).path)
                }, "")
                // As if the server had turned a scan down.
                let lost = ImportFolder.new(in: manager.temporaryDirectory).appendingPathComponent("Scan Beispiel.pdf")
                try? manager.createDirectory(at: lost.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data("%PDF-1.4".utf8).write(to: lost)
                temporary = [lost]
                typed.correspondent = self.state.correspondents.first?.id
                typed.tags = self.state.tags.prefix(1).map { $0.id }
                self.takeBack(ReturnedFiles(
                    file: ImportFile(url: lost, origin: .device), problem: .rejected(reason: "Die Datei ist beschädigt."),
                    fields: typed, account: self.state.sessionEpoch.current
                ))
            },
            {
                let shown = self.dialog?.demoState
                check("rejected scan comes back", shown?.names == ["Scan Beispiel.pdf"], "\(String(describing: shown))")
                check("reason of the server", shown?.message?.contains("Die Datei ist beschädigt.") == true, "\(shown?.message ?? "nothing")")
                check("details are kept", self.dialog?.demoFields == typed, "\(String(describing: self.dialog?.demoFields))")
                capture(self.dialog?.window, "46d-import-returned-light.png")
                press(36, "\r", self.dialog?.window)
            },
            {}, {}, {},
            {
                check("second try closes the dialog", window.attachedSheet == nil && !self.hasOpenUploads && self.inbox.isEmpty, "")
                check("scan is gone after the upload", temporary.allSatisfy { !manager.fileExists(atPath: $0.path) }, "")
                try? manager.removeItem(at: folder)
                clipboard.releaseGlobally()
            }
        ]
    }
}
