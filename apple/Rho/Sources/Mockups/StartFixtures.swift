#if DEBUG
import Foundation
import RhoMobileCore

// What a machine offers a new session or lead, and its folders, as the
// core's `StartChoices` and `Folders` would give them.
extension Fixtures {
    static let home = "/Users/matt"

    static func project(_ name: String, in folder: String = "Projects", git: Bool = true, ago: Int64?) -> Project {
        Project(path: "\(home)/\(folder)/\(name)", name: name, git: git, used: ago.map { t - $0 })
    }

    static let rhoUI = project("rho-ui", ago: 300)
    static let rho = project("rho", ago: 7200)

    static let startChoices = StartChoices(
        projects: [
            rhoUI,
            rho,
            project("rho-mobile", ago: 86400),
            project("tally", in: "src", ago: 3 * 86400),
            project("notes", in: "Documents", git: false, ago: 14 * 86400),
            Project(path: "\(home)/.rho/projects/gpui-kit", name: "gpui-kit", git: true, used: nil),
            Project(path: "\(home)/.rho/projects/zed", name: "zed", git: true, used: nil),
        ],
        runtimes: [
            RuntimeChoice(runtime: .rho, label: "Rho", unavailable: nil, models: [
                ModelPick(provider: "anthropic", model: "claude-opus-5-5", label: "Claude Opus 5.5"),
                ModelPick(provider: "openai", model: "gpt-5.5", label: "GPT-5.5"),
                ModelPick(provider: "google", model: "gemini-3-pro", label: "Gemini 3 Pro"),
            ], defaultModel: nil),
            RuntimeChoice(runtime: .claudeCode, label: "Claude Code", unavailable: nil, models: [
                ModelPick(provider: "claude-code", model: "sonnet", label: "Sonnet"),
                ModelPick(provider: "claude-code", model: "opus", label: "Opus"),
            ], defaultModel: "Sonnet"),
            RuntimeChoice(
                runtime: .antigravity, label: "Antigravity",
                unavailable: "antigravity: agy not found on PATH", models: [], defaultModel: nil
            ),
        ],
        home: home
    )

    static let homeFolder = Folders(path: home, project: Project(path: home, name: "matt", git: false, used: nil), subfolders: [
        Subfolder(name: "Documents", path: "\(home)/Documents", git: false),
        Subfolder(name: "dotfiles", path: "\(home)/dotfiles", git: true),
        Subfolder(name: "Downloads", path: "\(home)/Downloads", git: false),
        Subfolder(name: "Projects", path: "\(home)/Projects", git: false),
        Subfolder(name: "src", path: "\(home)/src", git: false),
    ])

    static let website = project("website", ago: nil)

    /// The machine's folders by path, "" for its home.
    static let folders: [String: Folders] = [
        "/": Folders(path: "/", project: Project(path: "/", name: "/", git: false, used: nil), subfolders: [
            Subfolder(name: "Users", path: "/Users", git: false),
            Subfolder(name: "Volumes", path: "/Volumes", git: false),
        ]),
        "/Users": Folders(path: "/Users", project: Project(path: "/Users", name: "Users", git: false, used: nil), subfolders: [
            Subfolder(name: "matt", path: home, git: false),
        ]),
        "/Volumes": Folders(path: "/Volumes", project: Project(path: "/Volumes", name: "Volumes", git: false, used: nil), subfolders: []),
        "": homeFolder,
        home: homeFolder,
        website.path: Folders(path: website.path, project: website, subfolders: [
            Subfolder(name: "assets", path: "\(website.path)/assets", git: false),
        ]),
        "\(website.path)/assets": Folders(path: "\(website.path)/assets", project: website, subfolders: []),
        "\(home)/Projects": Folders(path: "\(home)/Projects", project: Project(path: "\(home)/Projects", name: "Projects", git: false, used: nil), subfolders: [
            Subfolder(name: "rho", path: "\(home)/Projects/rho", git: true),
            Subfolder(name: "rho-mobile", path: "\(home)/Projects/rho-mobile", git: true),
            Subfolder(name: "rho-ui", path: "\(home)/Projects/rho-ui", git: true),
            Subfolder(name: "website", path: website.path, git: true),
        ]),
    ]
}
#endif
