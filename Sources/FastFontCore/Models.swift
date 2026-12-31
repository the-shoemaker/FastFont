import Foundation

public enum FontHealth: String, Codable, Sendable {
    case valid
    case warning
    case broken
    /// The file is gone, but FastFont's own copy is still switched on.
    case missing
}

public struct FontAxisMetadata: Hashable, Codable, Sendable {
    public let name: String
    public let identifier: Int
    public let minimum: Double
    public let maximum: Double
    public let defaultValue: Double

    public init(name: String, identifier: Int, minimum: Double, maximum: Double, defaultValue: Double) {
        self.name = name
        self.identifier = identifier
        self.minimum = minimum
        self.maximum = maximum
        self.defaultValue = defaultValue
    }

    /// Google names its axes by their tag, and the identifier is the same four letters.
    public init(_ a: GoogleFamily.Axis) {
        self.init(name: a.tag, identifier: a.tag.utf8.reduce(0) { $0 << 8 | Int($1) }, minimum: a.min, maximum: a.max, defaultValue: a.usual)
    }

    /// The four letters of the axis, such as wght.
    public var tag: String { String([24, 16, 8, 0].compactMap { UnicodeScalar(UInt8(truncatingIfNeeded: identifier >> $0)) }.map(Character.init)) }

    /// The axes of several styles together, each once and with its widest range.
    public static func together(_ lists: some Sequence<[FontAxisMetadata]>) -> [FontAxisMetadata] {
        var all: [FontAxisMetadata] = [], last: [FontAxisMetadata]?
        // The styles inside one file all say the same.
        for list in lists where list != last {
            last = list
            for a in list {
                if let i = all.firstIndex(where: { $0.identifier == a.identifier }) {
                    let b = all[i]
                    all[i] = .init(name: b.name, identifier: b.identifier, minimum: min(a.minimum, b.minimum), maximum: max(a.maximum, b.maximum), defaultValue: b.defaultValue)
                } else { all.append(a) }
            }
        }
        return all
    }
}

public struct FontMetadata: Hashable, Codable, Sendable {
    public let version: String?
    public let copyright: String?
    public let trademark: String?
    public let manufacturer: String?
    public let designer: String?
    public let designerURL: String?
    public let vendorURL: String?
    public let license: String?
    public let licenseURL: String?
    public let fontDescription: String?
    public let tableTags: [String]
    public let variationAxes: [FontAxisMetadata]
    public let supportedScripts: [String]

    public init(version: String? = nil, copyright: String? = nil, trademark: String? = nil, manufacturer: String? = nil, designer: String? = nil, designerURL: String? = nil, vendorURL: String? = nil, license: String? = nil, licenseURL: String? = nil, fontDescription: String? = nil, tableTags: [String] = [], variationAxes: [FontAxisMetadata] = [], supportedScripts: [String] = []) {
        self.version = version
        self.copyright = copyright
        self.trademark = trademark
        self.manufacturer = manufacturer
        self.designer = designer
        self.designerURL = designerURL
        self.vendorURL = vendorURL
        self.license = license
        self.licenseURL = licenseURL
        self.fontDescription = fontDescription
        self.tableTags = tableTags
        self.variationAxes = variationAxes
        self.supportedScripts = supportedScripts
    }
}

public struct FontRecord: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let fileID: String
    public let sourceID: UUID
    public let url: URL
    public let faceIndex: Int
    public let familyName: String
    public let styleName: String
    public let fullName: String
    public let postScriptName: String?
    public let format: String
    public let isVariable: Bool
    public let glyphCount: Int
    public let health: FontHealth
    public let metadata: FontMetadata?
    public var dateAdded: Date?
    public var isActive: Bool
    public var isFavorite: Bool

    public init(
        id: String,
        fileID: String,
        sourceID: UUID,
        url: URL,
        faceIndex: Int,
        familyName: String,
        styleName: String,
        fullName: String,
        postScriptName: String?,
        format: String,
        isVariable: Bool,
        glyphCount: Int,
        health: FontHealth,
        metadata: FontMetadata? = nil,
        dateAdded: Date? = nil,
        isActive: Bool = false,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.fileID = fileID
        self.sourceID = sourceID
        self.url = url
        self.faceIndex = faceIndex
        self.familyName = familyName
        self.styleName = styleName
        self.fullName = fullName
        self.postScriptName = postScriptName
        self.format = format
        self.isVariable = isVariable
        self.glyphCount = glyphCount
        self.health = health
        self.metadata = metadata
        self.dateAdded = dateAdded
        self.isActive = isActive
        self.isFavorite = isFavorite
    }
}

public struct FontSource: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var rootURL: URL
    public var includeInGlobalSearch: Bool
    public var autoActivateNewFonts: Bool
    public var bookmark: Data?
    public var lastScan: Date?

    public init(
        id: UUID = UUID(),
        name: String,
        rootURL: URL,
        includeInGlobalSearch: Bool = true,
        autoActivateNewFonts: Bool = false,
        bookmark: Data? = nil,
        lastScan: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.rootURL = rootURL
        self.includeInGlobalSearch = includeInGlobalSearch
        self.autoActivateNewFonts = autoActivateNewFonts
        self.bookmark = bookmark
        self.lastScan = lastScan
    }
}

public struct FontCollection: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var familyNames: Set<String>
    public var faceIDs: Set<String>
    public var autoActivateNewFonts: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        familyNames: Set<String> = [],
        faceIDs: Set<String> = [],
        autoActivateNewFonts: Bool = false
    ) {
        self.id = id
        self.name = name
        self.familyNames = familyNames
        self.faceIDs = faceIDs
        self.autoActivateNewFonts = autoActivateNewFonts
    }
}

public enum SmartActivationState: String, Codable, Sendable, CaseIterable {
    case any
    case active
    case inactive
}

public struct SmartFilterCriteria: Hashable, Codable, Sendable {
    public var searchText: String
    public var activation: SmartActivationState
    public var formats: Set<String>
    public var styleTraits: Set<String>
    public var variableOnly: Bool
    public var favoritesOnly: Bool
    public var requiredTableTags: Set<String>
    public var scripts: Set<String>
    public var sourceIDs: Set<UUID>
    public var minimumStyles: Int?
    public var maximumStyles: Int?
    /// Missing in filters saved before 1.2.
    public var licences: Set<FontLicence>?

    public init(searchText: String = "", activation: SmartActivationState = .any, formats: Set<String> = [], styleTraits: Set<String> = [], variableOnly: Bool = false, favoritesOnly: Bool = false, requiredTableTags: Set<String> = [], scripts: Set<String> = [], sourceIDs: Set<UUID> = [], minimumStyles: Int? = nil, maximumStyles: Int? = nil, licences: Set<FontLicence>? = nil) {
        self.searchText = searchText
        self.activation = activation
        self.formats = formats
        self.styleTraits = styleTraits
        self.variableOnly = variableOnly
        self.favoritesOnly = favoritesOnly
        self.requiredTableTags = requiredTableTags
        self.scripts = scripts
        self.sourceIDs = sourceIDs
        self.minimumStyles = minimumStyles
        self.maximumStyles = maximumStyles
        self.licences = licences
    }
}

public struct SmartFontFilter: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var criteria: SmartFilterCriteria
    public var autoActivateNewMatches: Bool

    public init(id: UUID = UUID(), name: String, criteria: SmartFilterCriteria, autoActivateNewMatches: Bool = false) {
        self.id = id
        self.name = name
        self.criteria = criteria
        self.autoActivateNewMatches = autoActivateNewMatches
    }
}

public struct FolderActivationRule: Hashable, Codable, Sendable {
    public let sourceID: UUID
    public let relativePath: String
    public var autoActivateNewFonts: Bool

    public init(sourceID: UUID, relativePath: String, autoActivateNewFonts: Bool = false) {
        self.sourceID = sourceID
        self.relativePath = relativePath
        self.autoActivateNewFonts = autoActivateNewFonts
    }
}

public struct LibraryState: Codable, Sendable {
    public var sources: [FontSource]
    public var fonts: [FontRecord]
    public var collections: [FontCollection]
    public var activationClaims: ActivationClaimSet?
    public var smartFilters: [SmartFontFilter]?
    public var folderRules: [FolderActivationRule]?

    public init(sources: [FontSource] = [], fonts: [FontRecord] = [], collections: [FontCollection] = [], activationClaims: ActivationClaimSet? = nil, smartFilters: [SmartFontFilter]? = nil, folderRules: [FolderActivationRule]? = nil) {
        self.sources = sources
        self.fonts = fonts
        self.collections = collections
        self.activationClaims = activationClaims
        self.smartFilters = smartFilters
        self.folderRules = folderRules
    }
}

public enum LibraryLocation: Hashable, Sendable {
    case all
    case active
    case inactive
    case favorites
    case issues
    case recentlyAdded
    case duplicates
    case playground
    case finder
    case provider(String)
    case source(UUID)
    case folder(UUID, String)
    case collection(UUID)
    case smartFilter(UUID)
}

