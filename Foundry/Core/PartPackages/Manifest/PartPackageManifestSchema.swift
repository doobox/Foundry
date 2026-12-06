import Foundation
import CoreFoundation

nonisolated enum FoundryPartAPI {
    static let supportedVersions = 1...1
    static let currentVersion = supportedVersions.upperBound
}

nonisolated enum PartPackageManifestSchema {
    private static let partIdentifierExpression = try! NSRegularExpression(
        pattern: #"^[a-z](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$"#
    )

    enum SchemaError: Error, LocalizedError {
        case rootIsNotDictionary
        case missingPartIdentifier

        var errorDescription: String? {
            switch self {
            case .rootIsNotDictionary:
                "manifest.json must contain a dictionary at its root."
            case .missingPartIdentifier:
                "A part manifest.json requires a non-empty id."
            }
        }
    }

    private static let partKeys: Set<String> = [
        "minimumAPIVersion", "id", "title", "description", "author", "version", "group",
        "tags", "showsInPartLibrary", "allowedParents", "icon", "inspector", "templates", "assets", "helpURL",
        "requiresPHP", "libraries"
    ]
    private static let iconKeys: Set<String> = ["file", "symbol"]
    private static let propertyKeys: Set<String> = [
        "id", "label", "title", "body", "systemImage", "defaults", "responsive", "subtitle", "buttonText", "units", "noneValue", "tooltip", "linked", "axis",
        "type", "font", "showsFamily", "showsWeight", "showsStyle", "showsSize", "minimum", "maximum", "step", "options", "themeValues", "allowsCustom", "opacity", "outputFormat",
        "count", "ticks", "editableValue", "tickLabels", "valueLabels", "minimumLabel", "maximumLabel", "neutralValue", "trueValue", "falseValue", "colourSections", "omitColourSections",
        "buttonIcon", "activeButtonText", "activeButtonIcon", "selectionMode", "fontSize", "argument1", "argument2", "operation", "round", "absoluteURL", "presentation", "visibleWhen", "outputWhenHidden", "alt", "focalPoint", "renditions", "accepts", "pickerItems", "initial", "containment", "height", "controls", "itemLabel"
    ]
    private static let visibleWhenKeys: Set<String> = ["id", "operation", "value", "all", "any"]
    private static let optionKeys: Set<String> = ["value", "title", "systemImage"]
    private static let templateKeys: Set<String> = ["html", "editorCSS", "files", "htmlContributions"]
    private static let templateFileKeys: Set<String> = ["path", "scope", "placement", "closure"]
    private static let htmlContributionKeys: Set<String> = ["placement", "template"]
    private static let libraryKeys: Set<String> = ["id", "majorVersion"]
    private static let assetKeys: Set<String> = ["path", "scope"]
    private static let renditionKeys: Set<String> = ["id", "maximumDimension"]
    private static let controlGroupKeys: Set<String> = [
        "type", "id", "targetSelector", "backgroundTypes", "supportsHover", "colourSections", "include", "defaults", "visibleWhen", "outputWhenHidden", "excludeControls", "allowedOptions"
    ]
    private static let sectionKeys: Set<String> = ["section", "systemImage", "visibleWhen", "controls"]

    static func inspect(_ data: Data) throws -> String {
        let dictionary = try rootDictionary(from: data)
        guard let identifier = dictionary["id"] as? String,
              !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SchemaError.missingPartIdentifier
        }
        return identifier
    }

    static func diagnostics(for data: Data) throws -> [PartPackageDiagnostic] {
        let prepared = try preparingControls(in: data)
        return prepared.warnings + (try validatePreparedData(prepared.data))
    }

    /// Strip recognised, inapplicable settings before either validation or decoding.
    /// Unknown keys are discarded too; warnings still point out possible spelling mistakes.
    static func preparingControls(in data: Data) throws -> (data: Data, warnings: [PartPackageDiagnostic]) {
        var root = try rootDictionary(from: data)
        var warnings: [PartPackageDiagnostic] = []
        func visit(_ value: Any, location: String) -> Any {
            guard var entry = value as? [String: Any] else { return value }
            if let name = entry["type"] as? String, let kind = PartPackageControl.Kind(rawValue: name) {
                for key in entry.keys.sorted() where !propertyKeys.contains(key) || !supports(key, for: kind) {
                    // Explicitly false is equivalent to omitting a non-responsive flag.
                    if !(key == "responsive" && (entry[key].map(isBoolean) == true) && entry[key] as? Bool == false) {
                        let removedColourSections = kind == .foregroundColor && key == "colourSections"
                        warnings.append(.init(severity: removedColourSections ? .error : .warning, location: "\(location):\(key)",
                            message: removedColourSections
                                ? "foregroundColor selects foreground colours automatically. Use omitColourSections to hide a picker group."
                                : propertyKeys.contains(key)
                                    ? "\(name) does not support '\(key)'; this setting was ignored."
                                    : "Unknown key '\(key)'; this setting was ignored. Check the spelling."))
                    }
                    entry.removeValue(forKey: key)
                }
            } else if let name = entry["type"] as? String, PartPackageControlGroup.Kind(rawValue: name) != nil {
                let knownKeys = propertyKeys.union(controlGroupKeys)
                for key in entry.keys.sorted() {
                    let supported = controlGroupKeys.contains(key)
                        && (!["backgroundTypes", "supportsHover"].contains(key) || name == "background")
                        && (key != "colourSections" || ["background", "foreground"].contains(name))
                        && (key != "include" || name == "colourControls")
                        && (key != "outputWhenHidden" || name == "colourControls")
                    guard !supported else { continue }
                    warnings.append(.init(severity: .warning, location: "\(location):\(key)",
                        message: knownKeys.contains(key)
                            ? "\(name) does not support '\(key)'; this setting was ignored."
                            : "Unknown key '\(key)'; this setting was ignored. Check the spelling."))
                    entry.removeValue(forKey: key)
                }
            }
            // Only visit declaration arrays, never defaults or condition payloads.
            if entry["type"] == nil || entry["type"] as? String == "collection",
               let controls = entry["controls"] as? [Any] {
                entry["controls"] = controls.enumerated().map { visit($0.element, location: "\(location).controls[\($0.offset)]") }
            }
            return entry
        }
        if let inspector = root["inspector"] as? [Any] {
            root["inspector"] = inspector.enumerated().map { visit($0.element, location: "manifest.json:inspector[\($0.offset)]") }
        }
        return (try JSONSerialization.data(withJSONObject: root), warnings)
    }

    private static func supports(_ key: String, for type: PartPackageControl.Kind) -> Bool {
        let common: Set<String> = ["type", "id", "label", "subtitle", "defaults", "responsive", "tooltip", "visibleWhen", "outputWhenHidden"]
        switch type {
        case .divider: return ["type", "id", "visibleWhen"].contains(key)
        case .spacer: return ["type", "id", "height", "visibleWhen"].contains(key)
        case .note: return ["type", "id", "title", "body", "systemImage", "visibleWhen"].contains(key)
        case .childPicker:
            return ["type", "id", "label", "tooltip", "visibleWhen", "buttonText", "buttonIcon", "accepts", "pickerItems", "initial", "minimum", "maximum", "containment"].contains(key)
        case .collection:
            return common.subtracting(["responsive"]).union(["controls", "itemLabel"]).contains(key)
        case .themeSpacing: return common.union(["noneValue"]).contains(key)
        case .space: return common.union(["axis"]).contains(key)
        case .themePadding, .themeMargin, .themeRadius, .borderSides: return common.contains(key)
        case .edges, .corners: return common.union(["units", "linked"]).contains(key)
        case .themeBorder: return common.union(["showsStyle"]).contains(key)
        default: break
        }
        if type.isColourPicker, ["responsive", "count", "themeValues", "options", "allowsCustom", "opacity", "outputFormat"].contains(key) { return false }
        if key == "responsive", [.themeColors, .link, .video].contains(type) { return false }
        if key == "count", [.themeColors, .themeFont, .themeFontSize, .themeStackingOrder, .pageFolder, .themeShadow, .image, .svg, .video, .link].contains(type) { return false }
        if ["themeValues", "options", "allowsCustom"].contains(key),
           [.themeColors, .themeFont, .themeFontSize, .themeStackingOrder, .pageFolder].contains(type) { return false }
        if ["themeValues", "allowsCustom"].contains(key), type == .select { return false }
        switch key {
        case "colourSections": return type.isColourPicker && type != .foregroundColor
        case "omitColourSections": return type == .foregroundColor
        case "presentation": return type == .select || type == .toggle
        case "opacity", "outputFormat": return type == .color
        case "font": return type == .fontWeight || type == .fontStyle
        case "showsFamily", "showsWeight", "showsStyle", "showsSize": return type == .themeFont
        case "linked": return false // edges/corners handled above
        case "axis": return false // space handled above
        case "noneValue": return false // themeSpacing handled above
        case "title", "body", "systemImage", "height", "controls", "itemLabel", "accepts", "pickerItems", "initial", "containment": return false
        case "alt": return type == .image || type == .svg
        case "focalPoint", "renditions": return type == .image
        case "buttonText", "buttonIcon", "activeButtonText", "activeButtonIcon", "selectionMode": return type == .button
        case "ticks", "editableValue", "tickLabels", "valueLabels", "minimumLabel", "maximumLabel", "neutralValue": return type == .slider
        default: return true
        }
    }

    static func validatePreparedData(_ data: Data) throws -> [PartPackageDiagnostic] {
        let dictionary = try rootDictionary(from: data)
        var diagnostics: [PartPackageDiagnostic] = []
        unknownKeys(in: dictionary, allowed: partKeys, location: "manifest.json", into: &diagnostics)
        validatePartFields(in: dictionary, into: &diagnostics)

        validateAPIVersion(in: dictionary, into: &diagnostics)
        validateReleaseVersion(in: dictionary, into: &diagnostics)

        validateDictionaryArray(dictionary["inspector"], key: "inspector", parent: "manifest.json", into: &diagnostics)
        let knownControlGroupKinds = Set(PartPackageControlGroup.Kind.allCases.map(\.rawValue))
        var seenControlGroupKinds: Set<String> = []
        var seenSectionNames: Set<String> = []
        dictionaries(in: dictionary["inspector"]).enumerated().forEach { index, entry in
            let location = "manifest.json:inspector[\(index)]"
            // An entry with no type at all is a section; an entry whose type
            // is present but malformed is still a control, so it gets the
            // control diagnostics rather than section ones.
            if entry["type"] == nil {
                validateControlSection(
                    entry,
                    location: location,
                    seenNames: &seenSectionNames,
                    seenKinds: &seenControlGroupKinds,
                    groupedKinds: knownControlGroupKinds,
                    into: &diagnostics
                )
                return
            }
            guard let type = entry["type"] as? String else {
                validateStandardOrThemeControl(entry, location: location, into: &diagnostics)
                return
            }
            if knownControlGroupKinds.contains(type) {
                validateGroupedControlReference(
                    entry,
                    type: type,
                    location: location,
                    seenKinds: &seenControlGroupKinds,
                    into: &diagnostics
                )
            } else {
                validateStandardOrThemeControl(entry, location: location, into: &diagnostics)
            }
        }
        if let templates = dictionary["templates"], !(templates is [String: Any]) {
            appendTypeError(key: "templates", expected: "a dictionary", location: "manifest.json", into: &diagnostics)
        }
        if let templates = dictionary["templates"] as? [String: Any] {
            unknownKeys(
                in: templates,
                allowed: templateKeys,
                location: "manifest.json:templates",
                into: &diagnostics
            )
            requireString("html", in: templates, location: "manifest.json:templates", into: &diagnostics)
            optionalString("editorCSS", in: templates, location: "manifest.json:templates", into: &diagnostics)
            validateDictionaryArray(templates["files"], key: "files", parent: "manifest.json:templates", into: &diagnostics)
            dictionaries(in: templates["files"]).enumerated().forEach { index, file in
                let fileLocation = "manifest.json:templates.files[\(index)]"
                unknownKeys(
                    in: file,
                    allowed: templateFileKeys,
                    location: fileLocation,
                    into: &diagnostics
                )
                validateTemplateFile(file, location: fileLocation, into: &diagnostics)
            }
            validateDictionaryArray(templates["htmlContributions"], key: "htmlContributions", parent: "manifest.json:templates", into: &diagnostics)
            dictionaries(in: templates["htmlContributions"]).enumerated().forEach { index, contribution in
                let location = "manifest.json:templates.htmlContributions[\(index)]"
                unknownKeys(in: contribution, allowed: htmlContributionKeys, location: location, into: &diagnostics)
                requireString("placement", in: contribution, location: location, into: &diagnostics)
                requireString("template", in: contribution, location: location, into: &diagnostics)
                if let placement = contribution["placement"] as? String,
                   PartPackageHTMLContribution.Placement(rawValue: placement) == nil {
                    diagnostics.append(.init(severity: .error, location: "\(location).placement", message: "Unknown HTML contribution placement '\(placement)'."))
                }
            }
        }
        if let rawAssets = dictionary["assets"], !(rawAssets is [Any]) {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:assets",
                message: "assets must be an array of asset dictionaries."
            ))
        }
        if let assets = dictionary["assets"] as? [Any] {
            for (index, asset) in assets.enumerated() {
                let location = "manifest.json:assets[\(index)]"
                guard let dictionary = asset as? [String: Any] else {
                    diagnostics.append(.init(
                        severity: .error,
                        location: location,
                        message: "Each asset must be a dictionary containing path and an optional scope."
                    ))
                    continue
                }
                unknownKeys(
                    in: dictionary,
                    allowed: assetKeys,
                    location: location,
                    into: &diagnostics
                )
                guard let path = dictionary["path"] as? String,
                      !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    diagnostics.append(.init(severity: .error, location: "\(location):path", message: "A non-empty path string is required."))
                    continue
                }
                if let scope = dictionary["scope"] {
                    guard let value = scope as? String, value == "page" || value == "site" else {
                        diagnostics.append(.init(severity: .error, location: "\(location):scope", message: "scope must be 'page' or 'site'."))
                        continue
                    }
                }
            }
        }
        validateDictionaryArray(dictionary["libraries"], key: "libraries", parent: "manifest.json", into: &diagnostics)
        dictionaries(in: dictionary["libraries"]).enumerated().forEach { index, library in
            let location = "manifest.json:libraries[\(index)]"
            unknownKeys(
                in: library,
                allowed: libraryKeys,
                location: location,
                into: &diagnostics
            )
            requireString("id", in: library, location: location, into: &diagnostics)
            requireInteger("majorVersion", in: library, location: location, into: &diagnostics)
        }
        return diagnostics
    }

    private static func validatePartFields(in dictionary: [String: Any], into diagnostics: inout [PartPackageDiagnostic]) {
        requireString("id", in: dictionary, location: "manifest.json", into: &diagnostics)
        requireString("title", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalString("description", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalString("author", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalString("group", in: dictionary, location: "manifest.json", into: &diagnostics)
        if let group = dictionary["group"] as? String,
           !PartPackageGroup.allCases.contains(where: { $0.rawValue.caseInsensitiveCompare(group) == .orderedSame }) {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:group",
                message: "Unknown part group '\(group)'. Use one of the documented part groups."
            ))
        }
        optionalString("helpURL", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalBoolean("requiresPHP", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalBoolean("showsInPartLibrary", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalStringArray("tags", in: dictionary, location: "manifest.json", into: &diagnostics)
        optionalStringArray("allowedParents", in: dictionary, location: "manifest.json", into: &diagnostics)
        if let iconValue = dictionary["icon"] {
            if let icon = iconValue as? [String: Any] {
                for key in icon.keys.sorted() where !iconKeys.contains(key) {
                    diagnostics.append(.init(
                        severity: .warning,
                        location: "manifest.json:icon",
                        message: "Unknown key '\(key)' is ignored. Supported keys: file, symbol."
                    ))
                }
                optionalString("file", in: icon, location: "manifest.json:icon", into: &diagnostics)
                optionalString("symbol", in: icon, location: "manifest.json:icon", into: &diagnostics)
                if icon["file"] is String, icon["symbol"] is String {
                    diagnostics.append(.init(
                        severity: .warning,
                        location: "manifest.json:icon",
                        message: "Both file and symbol are declared; the file is used and the symbol is its fallback."
                    ))
                }
            } else {
                diagnostics.append(.init(
                    severity: .error,
                    location: "manifest.json:icon",
                    message: "icon must be a dictionary with file or symbol keys."
                ))
            }
        }
        if let identifiers = dictionary["allowedParents"] as? [String] {
            for (index, identifier) in identifiers.enumerated() where partIdentifierExpression.firstMatch(
                in: identifier,
                range: NSRange(identifier.startIndex..., in: identifier)
            ) == nil {
                diagnostics.append(.init(
                    severity: .error,
                    location: "manifest.json:allowedParents[\(index)]",
                    message: "Use a lowercase reverse-DNS part identifier."
                ))
            }
        }
        if dictionary["templates"] == nil {
            appendMissing("templates", expected: "dictionary", location: "manifest.json", into: &diagnostics)
        }
    }

    /// An `inspector` entry without a `type` declares a named section: its
    /// `section` key names it, `systemImage` sets the disclosure-header icon,
    /// and the nested `controls` — plain controls and Grouped-control
    /// references alike — all belong to it.
    private static func validateControlSection(
        _ entry: [String: Any],
        location: String,
        seenNames: inout Set<String>,
        seenKinds: inout Set<String>,
        groupedKinds: Set<String>,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        unknownKeys(in: entry, allowed: sectionKeys, location: location, into: &diagnostics)
        guard let name = entry["section"] as? String,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).section",
                message: "An inspector entry without a type is a section and requires a non-empty section name."
            ))
            return
        }
        optionalString("systemImage", in: entry, location: location, into: &diagnostics)
        if let visibleWhen = entry["visibleWhen"] as? [String: Any] {
            unknownKeys(in: visibleWhen, allowed: visibleWhenKeys, location: "\(location).visibleWhen", into: &diagnostics)
            validateVisibility(visibleWhen, location: "\(location).visibleWhen", into: &diagnostics)
        } else if entry["visibleWhen"] != nil {
            appendTypeError(key: "visibleWhen", expected: "a dictionary", location: location, into: &diagnostics)
        }
        if !seenNames.insert(name).inserted {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).section",
                message: "Duplicate section '\(name)'. Declare each section once and list its controls inside it."
            ))
        }
        guard let rawControls = entry["controls"] else { return }
        validateDictionaryArray(rawControls, key: "controls", parent: location, into: &diagnostics)
        dictionaries(in: rawControls).enumerated().forEach { index, control in
            let controlLocation = "\(location).controls[\(index)]"
            if control["type"] == nil {
                diagnostics.append(.init(
                    severity: .error,
                    location: controlLocation,
                    message: "Sections cannot nest inside sections; every entry here must be a control with a type."
                ))
                return
            }
            guard let type = control["type"] as? String else {
                validateStandardOrThemeControl(control, location: controlLocation, into: &diagnostics)
                return
            }
            if type == PartPackageControlGroup.Kind.advanced.rawValue {
                diagnostics.append(.init(
                    severity: .error,
                    location: controlLocation,
                    message: "The advanced group is Foundry's own Advanced section — declare it at the top level of the inspector."
                ))
                return
            }
            if groupedKinds.contains(type) {
                validateGroupedControlReference(
                    control,
                    type: type,
                    location: controlLocation,
                    seenKinds: &seenKinds,
                    into: &diagnostics
                )
                return
            }
            validateStandardOrThemeControl(control, location: controlLocation, into: &diagnostics)
        }
    }

    private static func validateStandardOrThemeControl(
        _ property: [String: Any],
        location: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        unknownKeys(in: property, allowed: propertyKeys, location: location, into: &diagnostics)
        validateProperty(property, location: location, into: &diagnostics)
        if let themeValues = property["themeValues"], !(themeValues is String) {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).themeValues",
                message: "themeValues must be a string."
            ))
        }
        if property["type"] as? String == PartPackageControl.Kind.select.rawValue {
            for key in ["themeValues", "allowsCustom"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)",
                    message: "Select supports only declared options; remove \(key)."))
            }
            if let presentation = property["presentation"] as? String,
               !["menu", "segmented"].contains(presentation) {
                diagnostics.append(.init(severity: .error, location: "\(location).presentation", message: "A select presentation must be menu or segmented."))
            }
        } else if property["type"] as? String == PartPackageControl.Kind.toggle.rawValue {
            if let presentation = property["presentation"] as? String,
               !["checkbox", "switch"].contains(presentation) {
                diagnostics.append(.init(severity: .error, location: "\(location).presentation", message: "A toggle presentation must be checkbox or switch."))
            }
        } else if property["presentation"] != nil {
            diagnostics.append(.init(severity: .error, location: "\(location).presentation", message: "presentation is available only for select and toggle controls."))
        }
        if property["type"] as? String == PartPackageControl.Kind.themeShadow.rawValue,
           property["themeValues"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).themeValues",
                message: "A themeShadow control automatically uses theme shadows; remove themeValues."
            ))
        }

        if let visibleWhen = property["visibleWhen"] as? [String: Any] {
            unknownKeys(in: visibleWhen, allowed: visibleWhenKeys, location: "\(location).visibleWhen", into: &diagnostics)
            validateVisibility(visibleWhen, location: "\(location).visibleWhen", into: &diagnostics)
        }
        if let visibleWhen = property["visibleWhen"], !(visibleWhen is [String: Any]) {
            appendTypeError(key: "visibleWhen", expected: "a dictionary", location: location, into: &diagnostics)
        }
        optionalBoolean("outputWhenHidden", in: property, location: location, into: &diagnostics)
        if property["outputWhenHidden"] as? Bool == false,
           property["visibleWhen"] == nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).outputWhenHidden",
                message: "outputWhenHidden false requires visibleWhen."
            ))
        }
        validateDictionaryArray(property["options"], key: "options", parent: location, into: &diagnostics)
        dictionaries(in: property["options"]).enumerated().forEach { optionIndex, option in
            let optionLocation = "\(location):options[\(optionIndex)]"
            unknownKeys(
                in: option,
                allowed: optionKeys,
                location: optionLocation,
                into: &diagnostics
            )
            requireString("value", in: option, location: optionLocation, into: &diagnostics)
            requireString("title", in: option, location: optionLocation, into: &diagnostics)
            optionalString("systemImage", in: option, location: optionLocation, into: &diagnostics)
        }
    }

    /// Validates one `controls` entry that references a prebuilt Grouped
    /// control (`background`, `spacing`, `sizing`, `borders`, `effects`,
    /// `layout`), with shared configuration and type-specific capabilities.
    private static func validateGroupedControlReference(
        _ controlGroup: [String: Any],
        type: String,
        location: String,
        seenKinds: inout Set<String>,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        unknownKeys(in: controlGroup, allowed: controlGroupKeys, location: location, into: &diagnostics)
        let namespace = controlGroup["id"] as? String ?? type
        if !seenKinds.insert(namespace).inserted {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).type",
                message: "Control group '\(namespace)' is declared more than once."
            ))
        }
        if type == PartPackageControlGroup.Kind.advanced.rawValue {
            for key in controlGroup.keys.sorted() where key != "type" {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location).\(key)",
                    message: "The advanced group has no options; remove \(key)."
                ))
            }
            return
        }
        if let rawID = controlGroup["id"] {
            if let id = rawID as? String,
               id.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil {
                // Namespace is shared across all group types.
            } else {
                diagnostics.append(.init(severity: .error, location: location + ".id", message: "Group id must start with a letter and contain only letters, numbers, underscores, or hyphens."))
            }
        } else {
            diagnostics.append(.init(severity: .error, location: location + ".id", message: "Control group '\(type)' requires an id. Use a unique name for each instance."))
        }
        if let targetSelector = controlGroup["targetSelector"] {
            if !["reveal", "linkStyling"].contains(type) {
                diagnostics.append(.init(severity: .error, location: location + ".targetSelector", message: "targetSelector is available on Reveal and Link styling groups."))
            } else if let selector = targetSelector as? String,
                      !selector.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !selector.contains("{{"), !selector.contains("}}"),
                      (type != "linkStyling" || BootstrapEditorToken.safeValue(selector)) {
                // CSS selector syntax is checked by the browser against the
                // rendered part. Manifest targets are literal, not templates.
            } else {
                diagnostics.append(.init(severity: .error, location: location + ".targetSelector", message: "targetSelector must be a non-empty literal CSS selector, without template expressions or CSS declarations."))
            }
        }
        optionalStringArray("backgroundTypes", in: controlGroup, location: location, into: &diagnostics)
        optionalBoolean("supportsHover", in: controlGroup, location: location, into: &diagnostics)
        optionalStringArray("colourSections", in: controlGroup, location: location, into: &diagnostics)
        if type == "colourControls" {
            optionalBoolean("outputWhenHidden", in: controlGroup, location: location, into: &diagnostics)
        }
        if type == "colourControls" {
            requireStringArray("include", in: controlGroup, location: location, into: &diagnostics)
            if let included = controlGroup["include"] as? [String] {
                let allowed: Set<String> = ["themeColors", "foregroundColor", "backgroundColor", "borderColor", "linkColor"]
                if included.isEmpty || included.contains(where: { !allowed.contains($0) }) || Set(included).count != included.count {
                    diagnostics.append(.init(severity: .error, location: location + ".include", message: "include must name one or more distinct controls: themeColors, foregroundColor, backgroundColor, borderColor or linkColor."))
                }
            }
        }
        if controlGroup["colourSections"] != nil, !["background", "foreground"].contains(controlGroup["type"] as? String ?? "") {
            diagnostics.append(.init(severity: .error, location: location + ".colourSections", message: "colourSections applies to background and foreground control groups. Links always use link colours."))
        }
        if let sections = controlGroup["colourSections"] as? [String], sections.contains(where: { !PartColourToken.pickerSectionIDs.contains($0) }) {
            diagnostics.append(.init(severity: .error, location: location + ".colourSections", message: "Unknown colour section. Use themes, blackWhite, surfaces, foregrounds, borders, links, shadow or palettes."))
        }
        if let visibleWhen = controlGroup["visibleWhen"] as? [String: Any] {
            unknownKeys(in: visibleWhen, allowed: visibleWhenKeys, location: "\(location).visibleWhen", into: &diagnostics)
            validateVisibility(visibleWhen, location: "\(location).visibleWhen", into: &diagnostics)
        }
        if let visibleWhen = controlGroup["visibleWhen"], !(visibleWhen is [String: Any]) {
            appendTypeError(key: "visibleWhen", expected: "a dictionary", location: location, into: &diagnostics)
        }
        if type == PartPackageControlGroup.Kind.background.rawValue {
            validateControlGroupValues(
                controlGroup["backgroundTypes"],
                key: "backgroundTypes",
                permitted: Set(PartPackageControlGroup.BackgroundStyle.allCases.map(\.rawValue)),
                location: location,
                into: &diagnostics
            )
        }
        if type != "background" {
            for key in ["backgroundTypes", "supportsHover"] where controlGroup[key] != nil {
                diagnostics.append(.init(severity: .error, location: location + "." + key, message: "\(key) is available only on Background groups."))
            }
        }
        validateControlGroupSubsetting(controlGroup, type: type, location: location, into: &diagnostics)
    }

    /// Checks `excludeControls` and `allowedOptions` against the controls the group
    /// actually generates, so a typo is a build error rather than a control
    /// that silently stays put.
    private static func validateControlGroupSubsetting(
        _ controlGroup: [String: Any],
        type: String,
        location: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        guard controlGroup["excludeControls"] != nil || controlGroup["allowedOptions"] != nil || controlGroup["defaults"] != nil,
              let kind = PartPackageControlGroup.Kind(rawValue: type) else { return }
        // Generated before subsetting, so every declared name is checkable
        // against the group's full vocabulary.
        // An unusable backgroundTypes array is already reported on its own
        // key; fall back to the full vocabulary rather than pile confusing
        // "no such control" errors on top of it.
        let backgroundTypes = (controlGroup["backgroundTypes"] as? [String])?
            .compactMap(PartPackageControlGroup.BackgroundStyle.init(rawValue:)) ?? []
        let generated = PartPackageControlGroup(
            type: kind,
            id: kind.rawValue,
            backgroundTypes: backgroundTypes.isEmpty ? PartPackageControlGroup.BackgroundStyle.defaultStyles : backgroundTypes,
            supportsHover: controlGroup["supportsHover"] as? Bool ?? true,
            include: (controlGroup["include"] as? [String] ?? []).compactMap(PartPackageControl.Kind.init(rawValue:))
        ).properties.map { original in
            var property = original
            property.id = original.controlGroupSource?.localID ?? original.id
            property.visibleWhen = original.visibleWhen?.removingPrefix(kind.rawValue + ".")
            return property
        }
        let identifiers = Set(generated.map(\.id))
        if let rawDefaults = controlGroup["defaults"] {
            if let defaults = rawDefaults as? [String: Any] {
                for key in defaults.keys.sorted() where !identifiers.contains(key) {
                    diagnostics.append(.init(severity: .error, location: location + ".defaults." + key, message: "defaults must use a local generated control ID; '\(key)' is not generated by this group."))
                }
            } else {
                appendTypeError(key: "defaults", expected: "a dictionary", location: location, into: &diagnostics)
            }
        }

        if let excludeControls = controlGroup["excludeControls"] {
            optionalStringArray("excludeControls", in: controlGroup, location: location, into: &diagnostics)
            if let excludeControls = excludeControls as? [String] {
                if excludeControls.isEmpty {
                    diagnostics.append(.init(
                        severity: .error,
                        location: "\(location).excludeControls",
                        message: "excludeControls must name at least one control, or be removed."
                    ))
                }
                var seen: Set<String> = []
                for id in excludeControls {
                    if !seen.insert(id).inserted {
                        diagnostics.append(.init(
                            severity: .error,
                            location: "\(location).excludeControls",
                            message: "Duplicate excludeControls value '\(id)'."
                        ))
                    }
                    if !identifiers.contains(id) {
                        diagnostics.append(.init(
                            severity: .error,
                            location: "\(location).excludeControls",
                            message: "The \(type) group generates no control called '\(id)'."
                        ))
                    }
                }
                if Set(excludeControls) == identifiers {
                    diagnostics.append(.init(
                        severity: .error,
                        location: "\(location).excludeControls",
                        message: "excludeControls removes every control the \(type) group generates; remove the group instead."
                    ))
                }
            }
        }

        guard let raw = controlGroup["allowedOptions"] else { return }
        guard let overrides = raw as? [String: Any] else {
            appendTypeError(key: "allowedOptions", expected: "a dictionary", location: location, into: &diagnostics)
            return
        }
        for (id, value) in overrides.sorted(by: { $0.key < $1.key }) {
            let overrideLocation = "\(location).allowedOptions.\(id)"
            guard let property = generated.first(where: { $0.id == id }) else {
                diagnostics.append(.init(
                    severity: .error,
                    location: overrideLocation,
                    message: "The \(type) group generates no control called '\(id)'."
                ))
                continue
            }
            guard let permitted = property.control.options?.map(\.value), !permitted.isEmpty else {
                diagnostics.append(.init(
                    severity: .error,
                    location: overrideLocation,
                    message: "'\(id)' has no options to narrow; allowedOptions applies to selects only."
                ))
                continue
            }
            guard let values = value as? [String] else {
                appendTypeError(key: id, expected: "an array of strings", location: "\(location).allowedOptions", into: &diagnostics)
                continue
            }
            if values.isEmpty {
                diagnostics.append(.init(
                    severity: .error,
                    location: overrideLocation,
                    message: "allowedOptions must list at least one value."
                ))
            }
            var seen: Set<String> = []
            for option in values {
                if !seen.insert(option).inserted {
                    diagnostics.append(.init(
                        severity: .error,
                        location: overrideLocation,
                        message: "Duplicate allowedOptions value '\(option)'."
                    ))
                }
                if !permitted.contains(option) {
                    diagnostics.append(.init(
                        severity: .error,
                        location: overrideLocation,
                        message: "'\(option)' is not an option of '\(id)'. Available: \(permitted.joined(separator: ", "))."
                    ))
                }
            }
            if let override = (controlGroup["defaults"] as? [String: Any])?[id] as? String,
               !values.contains(override) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location).defaults.\(id)",
                    message: "The default '\(override)' is not one of the narrowed options for '\(id)'."
                ))
            }
            if let excludeControls = controlGroup["excludeControls"] as? [String], excludeControls.contains(id) {
                diagnostics.append(.init(
                    severity: .error,
                    location: overrideLocation,
                    message: "'\(id)' is omitted; narrowing its options has no effect."
                ))
            }
        }
    }

    private static func validateProperty(_ property: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        if property["default"] != nil {
            diagnostics.append(.init(severity: .error, location: location, message: "default is no longer supported; use defaults with an xs entry."))
            return
        }
        if property["showsValueField"] != nil {
            diagnostics.append(.init(severity: .error, location: location, message: "showsValueField is no longer supported; sliders always show their value. Use editableValue: true to make it an editable field."))
            return
        }
        var normalized = property
        normalized.removeValue(forKey: "defaults")
        guard let raw = property["defaults"] else {
            if let name = property["type"] as? String, name == "space" || PartPackageControl.Kind(rawValue: name)?.isColourPicker == true {
                normalized["default"] = "inherit"
            }
            var result: [PartPackageDiagnostic] = []
            validateResolvedProperty(normalized, location: location, into: &result)
            diagnostics += result.map { .init(severity: $0.severity, location: $0.location.replacingOccurrences(of: ":default", with: ":defaults"), message: $0.message.replacingOccurrences(of: "A default value", with: "A defaults dictionary with xs")) }
            return
        }
        if ["divider", "note", "math", "childPicker"].contains(property["type"] as? String ?? "") {
            diagnostics.append(.init(severity: .error, location: location + ":defaults", message: "This control does not support defaults."))
            return
        }
        guard var defaults = raw as? [String: Any] else {
            diagnostics.append(.init(severity: .error, location: location + ".defaults", message: "defaults requires a dictionary."))
            return
        }
        if property["type"] as? String == "space", defaults["xs"] == nil { defaults["xs"] = "inherit" }
        guard defaults["xs"] != nil else {
            diagnostics.append(.init(severity: .error, location: location + ".defaults", message: "defaults requires an xs value."))
            return
        }
        var seenBreakpoints: Set<ResponsiveBreakpoint> = []
        for (name, value) in defaults {
            guard name == "xs" || ResponsiveBreakpoint(manifestKey: name) != nil else {
                diagnostics.append(.init(severity: .error, location: location + ".defaults." + name, message: "Unknown breakpoint name."))
                continue
            }
            if let breakpoint = ResponsiveBreakpoint(manifestKey: name), !seenBreakpoints.insert(breakpoint).inserted {
                diagnostics.append(.init(severity: .error, location: location + ".defaults." + name, message: "Only one default may be declared for each breakpoint."))
            }
            if name != "xs" && property["responsive"] as? Bool != true {
                diagnostics.append(.init(severity: .error, location: location + ".defaults." + name, message: "Breakpoint defaults require responsive: true."))
            }
            if name != "xs" && property["type"] as? String == "image" {
                diagnostics.append(.init(severity: .error, location: location + ".defaults." + name, message: "Image asset defaults support xs only; responsive applies to focal points."))
            }
            if name != "xs", property["type"] as? String == "themeFont", property["showsFamily"] as? Bool == false {
                let baseFamily = (defaults["xs"] as? [String: Any])?["family"] as? String ?? defaults["xs"] as? String
                let family = (value as? [String: Any])?["family"] as? String ?? value as? String
                if family != baseFamily {
                    diagnostics.append(.init(severity: .error, location: location + ".defaults." + name, message: "A hidden font family is fixed; use the same family as xs."))
                }
            }
            normalized["default"] = value
            var result: [PartPackageDiagnostic] = []
            validateResolvedProperty(normalized, location: location, into: &result)
            diagnostics += result.map { .init(severity: $0.severity,
                location: $0.location.replacingOccurrences(of: ":default", with: ":defaults." + name).replacingOccurrences(of: ".default", with: ".defaults." + name),
                message: $0.message.replacingOccurrences(of: "default must", with: "defaults." + name + " must")) }
        }
    }

    private static func validateResolvedProperty(_ property: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        // Dividers and notes hold no value and nothing can refer to one, so an
        // id would be bookkeeping the developer gains nothing from.
        if let typeName = property["type"] as? String,
           PartPackageControl.Kind(rawValue: typeName)?.permitsOmittedID == true {
            optionalString("id", in: property, location: location, into: &diagnostics)
        } else {
            requireString("id", in: property, location: location, into: &diagnostics)
        }
        optionalString("tooltip", in: property, location: location, into: &diagnostics)
        optionalString("alt", in: property, location: location, into: &diagnostics)
        optionalBoolean("focalPoint", in: property, location: location, into: &diagnostics)
        if let rawRenditions = property["renditions"] {
            guard let renditions = rawRenditions as? [[String: Any]] else {
                appendTypeError(key: "renditions", expected: "an array of dictionaries", location: location, into: &diagnostics)
                return
            }
            var identifiers = Set<String>()
            for (index, rendition) in renditions.enumerated() {
                let renditionLocation = "\(location):renditions[\(index)]"
                unknownKeys(in: rendition, allowed: renditionKeys, location: renditionLocation, into: &diagnostics)
                requireString("id", in: rendition, location: renditionLocation, into: &diagnostics)
                requireInteger("maximumDimension", in: rendition, location: renditionLocation, into: &diagnostics)
                if let id = rendition["id"] as? String {
                    if id.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) == nil {
                        diagnostics.append(.init(
                            severity: .error,
                            location: "\(renditionLocation):id",
                            message: "A rendition id must start with a letter and contain only letters, numbers, underscores, or hyphens."
                        ))
                    }
                    if !identifiers.insert(id).inserted {
                        diagnostics.append(.init(severity: .error, location: "\(renditionLocation):id", message: "Rendition ids must be unique within an image control."))
                    }
                }
                if let maximumDimension = rendition["maximumDimension"].flatMap(integer), maximumDimension < 1 {
                    diagnostics.append(.init(severity: .error, location: "\(renditionLocation):maximumDimension", message: "maximumDimension must be greater than zero."))
                }
            }
        }

        guard let rawType = property["type"] else {
            appendMissing("type", expected: "control type string", location: location, into: &diagnostics)
            return
        }
        guard let typeName = rawType as? String else {
            appendTypeError(key: "type", expected: "a string", location: location, into: &diagnostics)
            return
        }
        guard let type = PartPackageControl.Kind(rawValue: typeName) else {
            diagnostics.append(.init(severity: .error, location: "\(location):type", message: "Unknown control type '\(typeName)'."))
            return
        }
        if type.isColourPicker {
            diagnostics.append(.init(severity: .error, location: "\(location):type",
                message: "Use colourControls with include to select one or more colour pickers."))
            return
        }
        if type == .collection {
            let allowed: Set<String> = [
                "type", "id", "label", "subtitle", "default", "tooltip", "visibleWhen", "outputWhenHidden",
                "controls", "itemLabel"
            ]
            unknownKeys(in: property, allowed: allowed, location: location, into: &diagnostics)
            optionalString("label", in: property, location: location, into: &diagnostics)
            optionalString("subtitle", in: property, location: location, into: &diagnostics)
            optionalString("tooltip", in: property, location: location, into: &diagnostics)
            optionalString("itemLabel", in: property, location: location, into: &diagnostics)
            validateDictionaryArray(property["controls"], key: "controls", parent: location, into: &diagnostics)
            let fields = dictionaries(in: property["controls"])
            if fields.isEmpty {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):controls",
                    message: "A collection requires at least one field control."
                ))
            }
            var fieldIDs = Set<String>()
            for (index, field) in fields.enumerated() {
                let fieldLocation = "\(location):controls[\(index)]"
                if field["type"] as? String == PartPackageControlGroup.Kind.colourControls.rawValue {
                    var seenGroups = Set<String>()
                    validateGroupedControlReference(field, type: "colourControls", location: fieldLocation,
                        seenKinds: &seenGroups, into: &diagnostics)
                    if let namespace = field["id"] as? String,
                       let included = field["include"] as? [String] {
                        for kind in included.compactMap(PartPackageControl.Kind.init(rawValue:)) {
                            guard let localID = kind.colourControlsLocalID else { continue }
                            if !fieldIDs.insert(namespace + "." + localID).inserted {
                                diagnostics.append(.init(severity: .error, location: "\(fieldLocation):id",
                                    message: "Collection field IDs must be unique."))
                            }
                        }
                    }
                    continue
                }
                if field["type"] as? String == PartPackageControl.Kind.collection.rawValue {
                    diagnostics.append(.init(
                        severity: .error,
                        location: "\(fieldLocation):type",
                        message: "Collections cannot be nested."
                    ))
                    continue
                }
                if let fieldID = field["id"] as? String, !fieldIDs.insert(fieldID).inserted {
                    diagnostics.append(.init(
                        severity: .error,
                        location: "\(fieldLocation):id",
                        message: "Collection field IDs must be unique."
                    ))
                }
                unknownKeys(in: field, allowed: propertyKeys, location: fieldLocation, into: &diagnostics)
                validateProperty(field, location: fieldLocation, into: &diagnostics)
            }
            guard let records = property["default"] as? [Any] else {
                appendTypeError(key: "default", expected: "an array of dictionaries", location: location, into: &diagnostics)
                return
            }
            for (index, record) in records.enumerated() where !(record is [String: Any]) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):default[\(index)]",
                    message: "Every collection default item must be a dictionary."
                ))
            }
            return
        }
        if type == .space {
            if let axis = property["axis"], !(axis is String) || !["x", "y"].contains(axis as? String ?? "") {
                diagnostics.append(.init(severity: .error, location: location + ":axis", message: "Space axis must be x or y."))
            }
        }
        if (type == .themeSpacing || type == .themePadding || type == .themeMargin || type == .themeRadius || type == .borderSides) {
            var allowed: Set<String> = ["type", "id", "label", "subtitle", "default", "responsive", "tooltip", "visibleWhen", "outputWhenHidden"]
            // Only the single-value control renders one declaration, so only
            // it can name the CSS its `none` token emits.
            if type == .themeSpacing { allowed.insert("noneValue") }
            unknownKeys(in: property, allowed: allowed, location: location, into: &diagnostics)
            if type != .themeSpacing, property["noneValue"] != nil {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location).noneValue",
                    message: "Only a themeSpacing control accepts noneValue."
                ))
            }
            optionalString("noneValue", in: property, location: location, into: &diagnostics)
        }
        if type == .edges || type == .corners {
            let allowed: Set<String> = ["type", "id", "label", "subtitle", "default", "responsive", "tooltip", "visibleWhen", "outputWhenHidden", "units", "linked"]
            unknownKeys(in: property, allowed: allowed, location: location, into: &diagnostics)
            optionalBoolean("linked", in: property, location: location, into: &diagnostics)
            if let units = property["units"] {
                let names = (units as? [Any])?.compactMap { $0 as? String }
                let permitted: Set<String> = ["px", "rem", "em", "%"]
                let isValid = names.map { !$0.isEmpty && $0.allSatisfy(permitted.contains) && Set($0).count == $0.count } ?? false
                if !isValid || (units as? [Any])?.count != names?.count {
                    diagnostics.append(.init(
                        severity: .error,
                        location: "\(location).units",
                        message: "units must be a non-empty array of distinct values from px, rem, em, and %."
                    ))
                }
            }
        }
        if type == .themeFont {
            for key in ["showsFamily", "showsWeight", "showsStyle", "showsSize"] {
                optionalBoolean(key, in: property, location: location, into: &diagnostics)
            }
            if let fields = property["default"] as? [String: Any] {
                unknownKeys(in: fields, allowed: ["family", "weight", "style", "size"], location: "\(location).default", into: &diagnostics)
                requireString("family", in: fields, location: "\(location).default", into: &diagnostics)
                optionalInteger("weight", in: fields, location: "\(location).default", into: &diagnostics)
                if fields["style"] != nil { requireString("style", in: fields, location: "\(location).default", into: &diagnostics) }
                if fields["size"] != nil { requireString("size", in: fields, location: "\(location).default", into: &diagnostics) }
            }
            for key in ["count", "themeValues", "options", "allowsCustom"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "A themeFont control does not accept \(key)."))
            }
        }
        if type == .themeFontSize {
            for key in ["count", "themeValues", "options", "allowsCustom"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "A themeFontSize control does not accept \(key)."))
            }
        }
        if property["colourSections"] != nil {
            optionalStringArray("colourSections", in: property, location: location, into: &diagnostics)
            if !type.isColourPicker {
                diagnostics.append(.init(severity: .error, location: "\(location).colourSections", message: "colourSections applies only to Bootstrap colour pickers."))
            }
            if let sections = property["colourSections"] as? [String],
               sections.contains(where: { !PartColourToken.pickerSectionIDs.contains($0) }) {
                diagnostics.append(.init(severity: .error, location: "\(location).colourSections", message: "Unknown colour section. Use themes, blackWhite, surfaces, foregrounds, borders, links, shadow or palettes."))
            }
        }
        if property["omitColourSections"] != nil {
            optionalStringArray("omitColourSections", in: property, location: location, into: &diagnostics)
            if let sections = property["omitColourSections"] as? [String] {
                let allowed = Set(PartColourPurpose.foreground.defaultSections)
                if sections.contains(where: { !allowed.contains($0) }) || Set(sections).count != sections.count {
                    diagnostics.append(.init(severity: .error, location: "\(location).omitColourSections", message: "Use distinct sections from foregrounds, themes and blackWhite."))
                }
            }
        }
        if type.isColourPicker {
            for key in ["count", "themeValues", "options", "allowsCustom", "opacity", "outputFormat"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "A themeColors control does not accept \(key)."))
            }
            if property["responsive"] as? Bool == true {
                diagnostics.append(.init(severity: .error, location: "\(location).responsive", message: "A themeColors control is not responsive."))
            }
        }
        if type == .themeStackingOrder {
            for key in ["count", "themeValues", "options", "allowsCustom"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "A themeStackingOrder control does not accept \(key)."))
            }
        }
        if type == .pageFolder {
            for key in ["count", "themeValues", "options", "allowsCustom"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "A pageFolder control does not accept \(key)."))
            }
        }
        if type == .themeBorder {
            unknownKeys(in: property, allowed: ["type", "id", "label", "subtitle", "default", "responsive", "tooltip", "visibleWhen", "outputWhenHidden", "showsStyle"], location: location, into: &diagnostics)
            for key in ["showsStyle"] {
                optionalBoolean(key, in: property, location: location, into: &diagnostics)
            }
        }
        if type == .fontWeight || type == .fontStyle {
            diagnostics.append(.init(severity: .error, location: "\(location).type", message: "Use one themeFont control with showsWeight/showsStyle instead of separate font controls."))
            for key in ["count", "options", "themeValues", "allowsCustom"] where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "A \(type.rawValue) control does not accept \(key)."))
            }
            if property["font"] != nil {
                requireString("font", in: property, location: location, into: &diagnostics)
            }
        } else if property["font"] != nil {
            diagnostics.append(.init(severity: .error, location: "\(location).font", message: "font is only supported by fontWeight and fontStyle controls."))
        }
        if type != .themeFont {
            for key in ["showsFamily", "showsWeight", "showsStyle", "showsSize"] where property[key] != nil {
                if type == .themeBorder && key == "showsStyle" { continue }
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "\(key) requires a themeFont control."))
            }
        }
        if type != .edges, type != .corners, property["linked"] != nil {
            diagnostics.append(.init(severity: .error, location: "\(location).linked", message: "linked requires an edges or corners control."))
        }
        if type == .childPicker {
            let supportedKeys: Set<String> = [
                "type", "id", "label", "tooltip", "visibleWhen", "buttonText", "buttonIcon",
                "accepts", "pickerItems", "initial", "minimum", "maximum", "containment"
            ]
            for key in property.keys where !supportedKeys.contains(key) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):\(key)",
                    message: "A childPicker control does not support \(key)."
                ))
            }
            if property["pickerItems"] == nil {
                appendMissing("pickerItems", expected: "array of part identifiers", location: location, into: &diagnostics)
            }
            optionalStringArray("accepts", in: property, location: location, into: &diagnostics)
            optionalStringArray("pickerItems", in: property, location: location, into: &diagnostics)
            optionalStringArray("initial", in: property, location: location, into: &diagnostics)
            for key in ["buttonText", "buttonIcon"] {
                optionalString(key, in: property, location: location, into: &diagnostics)
                if let value = property[key] as? String,
                   value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    diagnostics.append(.init(severity: .error, location: "\(location):\(key)",
                        message: "\(key) must not be empty. Omit it to use the default."))
                }
            }
            if let pickerItems = property["pickerItems"] as? [String], pickerItems.isEmpty {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):pickerItems",
                    message: "pickerItems must contain at least one part identifier."
                ))
            }
            optionalInteger("minimum", in: property, location: location, into: &diagnostics)
            optionalInteger("maximum", in: property, location: location, into: &diagnostics)
            optionalEnumString(
                "containment",
                values: ["open", "locked"],
                in: property,
                location: location,
                into: &diagnostics
            )
            if let minimum = property["minimum"].flatMap(integer), minimum < 0 {
                diagnostics.append(.init(severity: .error, location: "\(location):minimum", message: "minimum cannot be negative."))
            }
            if let maximum = property["maximum"].flatMap(integer), maximum < 1 {
                diagnostics.append(.init(severity: .error, location: "\(location):maximum", message: "maximum must be greater than zero."))
            }
            if let minimum = property["minimum"].flatMap(integer),
               let maximum = property["maximum"].flatMap(integer), minimum > maximum {
                diagnostics.append(.init(severity: .error, location: "\(location):minimum", message: "minimum cannot exceed maximum."))
            }
            let initial = property["initial"] as? [String] ?? []
            if let maximum = property["maximum"].flatMap(integer), initial.count > maximum {
                diagnostics.append(.init(severity: .error, location: "\(location):initial", message: "initial cannot exceed maximum."))
            }
            if let minimum = property["minimum"].flatMap(integer), initial.count < minimum {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):initial",
                    message: "initial must contain at least minimum children."
                ))
            }
            for key in ["pickerItems", "initial"] {
                guard let identifiers = property[key] as? [String] else { continue }
                for (index, identifier) in identifiers.enumerated() where partIdentifierExpression.firstMatch(
                    in: identifier,
                    range: NSRange(identifier.startIndex..., in: identifier)
                ) == nil {
                    diagnostics.append(.init(
                        severity: .error,
                        location: "\(location):\(key)[\(index)]",
                        message: "Use a lowercase reverse-DNS part identifier."
                    ))
                }
            }
            let accepts = property["accepts"] as? [String] ?? (property["pickerItems"] as? [String] ?? [])
            for (index, value) in accepts.enumerated() where value != "*" && partIdentifierExpression.firstMatch(
                in: value,
                range: NSRange(value.startIndex..., in: value)
            ) == nil {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):accepts[\(index)]",
                    message: "Use '*' or a lowercase reverse-DNS part identifier."
                ))
            }
            for (index, identifier) in initial.enumerated() where !accepts.contains("*") && !accepts.contains(identifier) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):initial[\(index)]",
                    message: "Every initial part must be permitted by accepts."
                ))
            }
            return
        }
        if type == .divider {
            let supportedKeys: Set<String> = ["type", "id", "visibleWhen"]
            for key in property.keys where !supportedKeys.contains(key) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):\(key)",
                    message: "A divider control does not support \(key)."
                ))
            }
        }
        if type == .spacer {
            let supportedKeys: Set<String> = ["type", "id", "height", "visibleWhen"]
            for key in property.keys where !supportedKeys.contains(key) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):\(key)",
                    message: "A spacer control does not support \(key)."
                ))
            }
            if let rawHeight = property["height"] {
                let range = PartPackageControl.spacerHeightRange
                if isNumber(rawHeight), let height = (rawHeight as? NSNumber)?.doubleValue {
                    if !range.contains(height) {
                        diagnostics.append(.init(
                            severity: .error,
                            location: "\(location):height",
                            message: "A spacer height must be between \(Int(range.lowerBound)) and \(Int(range.upperBound))."
                        ))
                    }
                } else {
                    appendTypeError(key: "height", expected: "a number", location: location, into: &diagnostics)
                }
            }
        } else if property["height"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):height",
                message: "height is supported only by spacer controls."
            ))
        }
        if type == .note {
            let supportedKeys: Set<String> = ["type", "id", "title", "body", "systemImage", "visibleWhen"]
            for key in property.keys where !supportedKeys.contains(key) {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):\(key)",
                    message: "A note control does not support \(key)."
                ))
            }
            optionalString("title", in: property, location: location, into: &diagnostics)
            requireString("body", in: property, location: location, into: &diagnostics)
            optionalString("systemImage", in: property, location: location, into: &diagnostics)
        } else {
            for key in ["title", "body", "systemImage"] where property[key] != nil {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):\(key)",
                    message: "\(key) is supported only by note controls."
                ))
            }
        }
        if type == .link {
            for key in ["count", "responsive"] where property[key] != nil {
                diagnostics.append(.init(
                    severity: .error,
                    location: "\(location):\(key)",
                    message: "A link control does not support \(key)."
                ))
            }
        }
        if type == .video, property["responsive"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):responsive",
                message: "A video control does not support responsive."
            ))
        }
        if type != .image && type != .svg, property["alt"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):alt",
                message: "alt is supported only by image and svg controls."
            ))
        }
        if type != .image, property["focalPoint"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):focalPoint",
                message: "focalPoint is supported only by image controls."
            ))
        }
        if type != .image, property["renditions"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):renditions",
                message: "renditions are supported only by image controls."
            ))
        }

        let count = property["count"].flatMap(integer)
        if property["count"] != nil && count == nil {
            appendTypeError(key: "count", expected: "an integer", location: location, into: &diagnostics)
        }
        if (type == .image || type == .svg), property["count"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).count",
                message: "A media control represents one named image or SVG; remove count and declare each property explicitly."
            ))
        }
        if type == .themeShadow, property["count"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).count",
                message: "A themeShadow control cannot be a multi control; use its visual layer editor instead."
            ))
        }
        if type == .video, property["count"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).count",
                message: "A video control represents one named video; remove count and declare each video property explicitly."
            ))
        }
        if property["count"] != nil {
            optionalStringArray("subtitle", in: property, location: location, into: &diagnostics)
            optionalStringArray("buttonText", in: property, location: location, into: &diagnostics)
            optionalStringArray("buttonIcon", in: property, location: location, into: &diagnostics)
            optionalStringArray("activeButtonText", in: property, location: location, into: &diagnostics)
            optionalStringArray("activeButtonIcon", in: property, location: location, into: &diagnostics)
            optionalStringArray("units", in: property, location: location, into: &diagnostics)
        } else {
            optionalString("subtitle", in: property, location: location, into: &diagnostics)
            optionalString("buttonText", in: property, location: location, into: &diagnostics)
            optionalString("buttonIcon", in: property, location: location, into: &diagnostics)
            optionalString("activeButtonText", in: property, location: location, into: &diagnostics)
            optionalString("activeButtonIcon", in: property, location: location, into: &diagnostics)
            if type == .edges || type == .corners {
                // The unit menu is a list even without count; membership is
                // validated with the control's own rules above.
                optionalStringArray("units", in: property, location: location, into: &diagnostics)
            } else {
                optionalString("units", in: property, location: location, into: &diagnostics)
            }
        }
        optionalString("label", in: property, location: location, into: &diagnostics)

        if type == .date {
            optionalString("minimum", in: property, location: location, into: &diagnostics)
            optionalString("maximum", in: property, location: location, into: &diagnostics)
        } else {
            for key in ["minimum", "maximum"] { optionalNumber(key, in: property, location: location, into: &diagnostics) }
        }
        optionalNumber("step", in: property, location: location, into: &diagnostics)
        for key in ["allowsCustom", "opacity", "editableValue", "round", "absoluteURL"] {
            optionalBoolean(key, in: property, location: location, into: &diagnostics)
        }
        optionalInteger("ticks", in: property, location: location, into: &diagnostics)
        validateSliderOptions(property, type: type, location: location, into: &diagnostics)
        for key in ["operation"] { optionalString(key, in: property, location: location, into: &diagnostics) }
        optionalEnumString("selectionMode", values: ["multiple", "single"], in: property, location: location, into: &diagnostics)
        optionalEnumString(
            "outputFormat",
            values: Set(PartPackageControl.ColorOutputFormat.allCases.map(\.rawValue)),
            in: property,
            location: location,
            into: &diagnostics
        )
        for key in ["default", "trueValue", "falseValue", "argument1", "argument2"] {
            if key == "default" && (type == .space || type == .themeSpacing || type == .themePadding || type == .themeMargin || type == .themeBorder || type == .borderSides || type == .themeRadius || type == .edges || type == .corners) { continue }
            if key == "default" && type == .themeFont && property[key] is [String: Any] { continue }
            if key == "default" && type == .color { continue }
            optionalPartValue(key, in: property, location: location, into: &diagnostics)
        }
        if type == .color, let value = property["default"] {
            validateColorDefault(value, count: count, location: location, into: &diagnostics)
        }

        let permitsMissingDefault = type == .divider || type == .spacer || type == .image || type == .svg || type == .video || type == .note || type == .math
        if !permitsMissingDefault && property["default"] == nil {
            appendMissing("default", expected: "value", location: location, into: &diagnostics)
        }
        optionalBoolean("responsive", in: property, location: location, into: &diagnostics)
        if type != .button, property["buttonText"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):buttonText",
                message: "buttonText is supported only by button controls."
            ))
        }
        if type != .button, property["buttonIcon"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):buttonIcon",
                message: "buttonIcon is supported only by button controls."
            ))
        }
        for key in ["activeButtonText", "activeButtonIcon"] where type != .button && property[key] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):\(key)",
                message: "\(key) is supported only by button controls."
            ))
        }
        if type != .button, property["selectionMode"] != nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):selectionMode",
                message: "selectionMode is supported only by button controls."
            ))
        } else if type == .button, property["selectionMode"] != nil, count == nil {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location):selectionMode",
                message: "selectionMode requires count."
            ))
        }
        if type == .image || type == .svg, let value = property["default"], !(value is String) {
            appendTypeError(key: "default", expected: "an asset path string", location: location, into: &diagnostics)
        }
    }

    private static func validateVisibility(_ visibleWhen: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        let expressionKeys = ["id", "all", "any"].filter { visibleWhen[$0] != nil }
        if expressionKeys.count != 1 {
            diagnostics.append(.init(severity: .error, location: location, message: "visibleWhen requires exactly one of id, all, or any."))
            return
        }
        if visibleWhen["id"] != nil {
            requireString("id", in: visibleWhen, location: location, into: &diagnostics)
        }
        optionalString("operation", in: visibleWhen, location: location, into: &diagnostics)
        optionalPartValue("value", in: visibleWhen, location: location, into: &diagnostics)
        for key in ["all", "any"] where visibleWhen[key] != nil {
            validateDictionaryArray(visibleWhen[key], key: key, parent: location, into: &diagnostics)
            if let conditions = visibleWhen[key] as? [Any], conditions.isEmpty {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "\(key) requires at least one condition."))
            }
            dictionaries(in: visibleWhen[key]).enumerated().forEach { index, condition in
                let childLocation = "\(location).\(key)[\(index)]"
                unknownKeys(in: condition, allowed: visibleWhenKeys, location: childLocation, into: &diagnostics)
                validateVisibility(condition, location: childLocation, into: &diagnostics)
            }
        }
    }

    private static func validateTemplateFile(_ file: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        requireString("path", in: file, location: location, into: &diagnostics)
        optionalEnumString("scope", values: ["instance", "page", "site"], in: file, location: location, into: &diagnostics)
        optionalEnumString("placement", values: ["headStart", "headEnd", "bodyStart", "bodyEnd"], in: file, location: location, into: &diagnostics)
        optionalBoolean("closure", in: file, location: location, into: &diagnostics)
    }

    private static func validateAPIVersion(
        in dictionary: [String: Any],
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        guard let rawVersion = dictionary["minimumAPIVersion"] else {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:minimumAPIVersion",
                message: "A minimumAPIVersion integer is required."
            ))
            return
        }
        guard let version = integer(rawVersion) else {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:minimumAPIVersion",
                message: "minimumAPIVersion must be an integer."
            ))
            return
        }
        if version > FoundryPartAPI.supportedVersions.upperBound {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:minimumAPIVersion",
                message: "This part requires Foundry part API \(version), but this version of Foundry supports through API \(FoundryPartAPI.supportedVersions.upperBound). Update Foundry to use this part."
            ))
        } else if version < FoundryPartAPI.supportedVersions.lowerBound {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:minimumAPIVersion",
                message: "This part requires Foundry part API \(version), which is no longer supported. The oldest supported API is \(FoundryPartAPI.supportedVersions.lowerBound)."
            ))
        }
    }

    private static func validateReleaseVersion(
        in dictionary: [String: Any],
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        guard let version = dictionary["version"] as? String else {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:version",
                message: "A semantic part version such as 1.0.0 is required."
            ))
            return
        }
        guard SemanticVersion(version) != nil else {
            diagnostics.append(.init(
                severity: .error,
                location: "manifest.json:version",
                message: "Use a semantic version in MAJOR.MINOR.PATCH form, for example 1.0.0."
            ))
            return
        }
    }

    private static func rootDictionary(from data: Data) throws -> [String: Any] {
        let value = try JSONSerialization.jsonObject(with: data)
        guard let dictionary = value as? [String: Any] else {
            throw SchemaError.rootIsNotDictionary
        }
        return dictionary
    }

    private static func validateDictionaryArray(
        _ value: Any?, key: String, parent: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        guard let value else { return }
        guard let array = value as? [Any] else {
            appendTypeError(key: key, expected: "an array of dictionaries", location: parent, into: &diagnostics)
            return
        }
        for (index, entry) in array.enumerated() where !(entry is [String: Any]) {
            diagnostics.append(.init(
                severity: .error,
                location: "\(parent):\(key)[\(index)]",
                message: "Each \(key) entry must be a dictionary."
            ))
        }
    }

    private static func requireString(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        guard let value = dictionary[key] else {
            appendMissing(key, expected: "string", location: location, into: &diagnostics)
            return
        }
        guard value is String else { appendTypeError(key: key, expected: "a string", location: location, into: &diagnostics); return }
    }

    private static let sliderOnlyKeys = ["tickLabels", "valueLabels", "minimumLabel", "maximumLabel", "neutralValue"]

    /// The structure of the slider-only keys. Whether their values fall
    /// inside the slider's range is checked once the manifest is decoded.
    private static func validateSliderOptions(_ property: [String: Any], type: PartPackageControl.Kind, location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        guard type == .slider else {
            for key in sliderOnlyKeys where property[key] != nil {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "Only a slider control accepts \(key)."))
            }
            return
        }
        for key in ["tickLabels", "valueLabels"] {
            guard let value = property[key] else { continue }
            guard let labels = value as? [String: Any] else {
                appendTypeError(key: key, expected: "a dictionary of value strings to label strings", location: location, into: &diagnostics)
                continue
            }
            for (valueKey, text) in labels {
                if Double(valueKey) == nil {
                    diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "'\(valueKey)' is not a number. Each \(key) key is a slider value written as a string, such as \"0\" or \"2.5\"."))
                }
                if (text as? String)?.isEmpty != false {
                    diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "The label for '\(valueKey)' must be a non-empty string."))
                }
            }
        }
        for key in ["minimumLabel", "maximumLabel"] {
            guard let value = property[key] else { continue }
            guard let label = value as? [String: Any] else {
                appendTypeError(key: key, expected: "a dictionary with title, systemImage, or both", location: location, into: &diagnostics)
                continue
            }
            unknownKeys(in: label, allowed: ["title", "systemImage"], location: "\(location).\(key)", into: &diagnostics)
            optionalString("title", in: label, location: "\(location).\(key)", into: &diagnostics)
            optionalString("systemImage", in: label, location: "\(location).\(key)", into: &diagnostics)
            let hasContent = ["title", "systemImage"].contains { (label[$0] as? String)?.isEmpty == false }
            if !hasContent {
                diagnostics.append(.init(severity: .error, location: "\(location).\(key)", message: "\(key) needs a title, a systemImage, or both."))
            }
        }
        optionalNumber("neutralValue", in: property, location: location, into: &diagnostics)
        if property["valueLabels"] != nil, isBoolean(property["editableValue"] as Any), property["editableValue"] as? Bool == true {
            diagnostics.append(.init(severity: .error, location: "\(location).valueLabels", message: "valueLabels replace the read-only value, so they cannot be combined with editableValue: true."))
        }
    }

    private static func optionalString(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        if let value = dictionary[key], !(value is String) {
            appendTypeError(key: key, expected: "a string", location: location, into: &diagnostics)
        }
    }

    private static func requireInteger(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        guard let value = dictionary[key] else {
            appendMissing(key, expected: "integer", location: location, into: &diagnostics)
            return
        }
        if integer(value) == nil { appendTypeError(key: key, expected: "an integer", location: location, into: &diagnostics) }
    }

    private static func optionalInteger(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        if let value = dictionary[key], integer(value) == nil {
            appendTypeError(key: key, expected: "an integer", location: location, into: &diagnostics)
        }
    }

    private static func optionalNumber(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        if let value = dictionary[key], !isNumber(value) {
            appendTypeError(key: key, expected: "a number", location: location, into: &diagnostics)
        }
    }

    private static func optionalBoolean(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        if let value = dictionary[key], !isBoolean(value) {
            appendTypeError(key: key, expected: "a Boolean", location: location, into: &diagnostics)
        }
    }

    private static func requireStringArray(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        guard dictionary[key] != nil else {
            appendMissing(key, expected: "array of strings", location: location, into: &diagnostics)
            return
        }
        optionalStringArray(key, in: dictionary, location: location, into: &diagnostics)
    }

    private static func optionalStringArray(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        guard let value = dictionary[key] else { return }
        guard let array = value as? [Any], array.allSatisfy({ $0 is String }) else {
            appendTypeError(key: key, expected: "an array of strings", location: location, into: &diagnostics)
            return
        }
    }

    private static func validateControlGroupValues(
        _ value: Any?,
        key: String,
        permitted: Set<String>,
        location: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        guard let value else { return }
        guard let values = value as? [String] else { return }
        if values.isEmpty {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).\(key)",
                message: "\(key) must contain at least one value."
            ))
            return
        }
        for (index, value) in values.enumerated() where !permitted.contains(value) {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).\(key)[\(index)]",
                message: "Unknown \(key) value '\(value)'."
            ))
        }
        var seen: Set<String> = []
        for (index, value) in values.enumerated() where !seen.insert(value).inserted {
            diagnostics.append(.init(
                severity: .error,
                location: "\(location).\(key)[\(index)]",
                message: "Duplicate \(key) value '\(value)'."
            ))
        }
    }

    private static func optionalEnumString(
        _ key: String, values: Set<String>, in dictionary: [String: Any], location: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        guard let value = dictionary[key] else { return }
        guard let string = value as? String else {
            appendTypeError(key: key, expected: "a string", location: location, into: &diagnostics)
            return
        }
        if !values.contains(string) {
            diagnostics.append(.init(severity: .error, location: "\(location):\(key)", message: "\(key) must be one of: \(values.sorted().joined(separator: ", "))."))
        }
    }

    /// A color default is a color string, or a light/dark pair — one entry per
    /// channel on a control with count.
    private static func validateColorDefault(
        _ value: Any,
        count: Int?,
        location: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        let path = location + ":default"
        guard let count else {
            if value is [Any] {
                diagnostics.append(.init(severity: .error, location: path, message: "A color control without count holds one color; give it count to hold several."))
                return
            }
            validateColorEntry(value, location: path, into: &diagnostics)
            return
        }
        guard let entries = value as? [Any] else {
            diagnostics.append(.init(severity: .error, location: path, message: "count is \(count), so the default must be one color per channel."))
            return
        }
        if entries.count != count {
            diagnostics.append(.init(severity: .error, location: path, message: "count is \(count), so the default needs \(count) entries."))
        }
        for (index, entry) in entries.enumerated() {
            validateColorEntry(entry, location: "\(path)[\(index)]", into: &diagnostics)
        }
    }

    private static func validateColorEntry(_ value: Any, location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        if let pair = value as? [String: Any] {
            unknownKeys(in: pair, allowed: ["light", "dark"], location: location, into: &diagnostics)
            for key in ["light", "dark"] where pair[key] == nil {
                diagnostics.append(.init(severity: .error, location: location, message: "A color pair needs both light and dark."))
            }
            for key in ["light", "dark"] {
                guard let component = pair[key], !(component is String) else { continue }
                diagnostics.append(.init(severity: .error, location: location, message: "\(key) must be a color string."))
            }
            return
        }
        guard value is String else {
            diagnostics.append(.init(severity: .error, location: location, message: "A color must be a color string or a light/dark pair."))
            return
        }
    }

    private static func optionalPartValue(_ key: String, in dictionary: [String: Any], location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        guard let value = dictionary[key], !isPartValue(value) else { return }
        appendTypeError(key: key, expected: "a string, number, Boolean, or array of those values", location: location, into: &diagnostics)
    }

    private static func appendMissing(_ key: String, expected: String, location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        diagnostics.append(.init(severity: .error, location: "\(location):\(key)", message: "A \(key) \(expected) is required."))
    }

    private static func appendTypeError(key: String, expected: String, location: String, into diagnostics: inout [PartPackageDiagnostic]) {
        diagnostics.append(.init(severity: .error, location: "\(location):\(key)", message: "\(key) must be \(expected)."))
    }

    private static func dictionaries(in value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func unknownKeys(
        in dictionary: [String: Any],
        allowed: Set<String>,
        location: String,
        into diagnostics: inout [PartPackageDiagnostic]
    ) {
        for key in dictionary.keys where !allowed.contains(key) {
            diagnostics.append(.init(
                severity: .warning,
                location: "\(location):\(key)",
                message: "Unknown key '\(key)'; this setting was ignored. Check the spelling."
            ))
        }
    }

    private static func isBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func isNumber(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) != CFBooleanGetTypeID()
    }

    private static func isPartValue(_ value: Any) -> Bool {
        if value is String || isBoolean(value) || isNumber(value) { return true }
        guard let array = value as? [Any] else { return false }
        return array.allSatisfy(isPartValue)
    }

    private static func integer(_ value: Any) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let doubleValue = number.doubleValue
        guard doubleValue.rounded() == doubleValue else { return nil }
        return number.intValue
    }
}

nonisolated struct SemanticVersion: Comparable, Sendable {
    private static let expression = try! NSRegularExpression(
        pattern: #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-((?:0|[1-9][0-9]*|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9][0-9]*|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$"#
    )

    let rawValue: String
    private let core: [Int]
    private let prerelease: [String]

    init?(_ rawValue: String) {
        let range = NSRange(rawValue.startIndex..., in: rawValue)
        guard Self.expression.firstMatch(in: rawValue, range: range)?.range == range else { return nil }
        self.rawValue = rawValue
        let versionAndBuild = rawValue.split(separator: "+", maxSplits: 1)[0]
        let parts = versionAndBuild.split(separator: "-", maxSplits: 1)
        core = parts[0].split(separator: ".").compactMap { Int($0) }
        prerelease = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.core != rhs.core { return lhs.core.lexicographicallyPrecedes(rhs.core) }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            if let leftNumber = Int(left), let rightNumber = Int(right) { return leftNumber < rightNumber }
            if Int(left) != nil { return true }
            if Int(right) != nil { return false }
            return left < right
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
