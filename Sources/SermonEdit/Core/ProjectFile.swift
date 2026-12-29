import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A SermonEdit project: the edits for one recording (JSON). The recording
    /// itself is not copied; the project remembers where it is.
    static let sermonEditProject = UTType(exportedAs: "com.sermonedit.project", conformingTo: .json)
}

enum ProjectFile {
    static let fileExtension = "sermonedit"

    /// Where new projects are suggested: ~/Documents/SermonEdit Projects.
    static var defaultFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("SermonEdit Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
