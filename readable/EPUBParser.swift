import Foundation

nonisolated enum EPUBParserError: LocalizedError, Sendable {
    case missingContainer
    case missingOPFPath
    case missingSpine

    var errorDescription: String? {
        switch self {
        case .missingContainer:
            return "META-INF/container.xml não encontrado."
        case .missingOPFPath:
            return "Arquivo OPF não encontrado no container.xml."
        case .missingSpine:
            return "Nenhuma seção legível encontrada no EPUB."
        }
    }
}

nonisolated enum EPUBParser {
    static func extractTitle(from url: URL) -> String {
        extractMetadata(from: url).title
    }

    static func extractMetadata(from url: URL) -> EPUBMetadata {
        let fallback = url.deletingPathExtension().lastPathComponent
        guard let archive = try? ZIPArchive(url: url),
              let opf = try? loadOPF(from: archive) else {
            return EPUBMetadata(title: fallback, coverImageData: nil)
        }

        let trimmedTitle = opf.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (trimmedTitle?.isEmpty == false) ? trimmedTitle! : fallback
        let coverData = extractCoverData(from: archive, opf: opf)
        return EPUBMetadata(title: title, coverImageData: coverData)
    }

    static func parseBook(at url: URL) throws -> EPUBBook {
        let archive = try ZIPArchive(url: url)
        let opf = try loadOPF(from: archive)
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let title = opf.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (title?.isEmpty == false) ? title! : fallbackTitle

        guard !opf.spine.isEmpty else {
            throw EPUBParserError.missingSpine
        }

        let opfDirectory = parentDirectory(of: opf.path)
        var chapters: [EPUBChapter] = []

        for (index, idref) in opf.spine.enumerated() {
            guard let item = opf.manifest[idref], isReadableItem(item) else {
                continue
            }

            let resolvedPath = resolveRelativePath(item.href, relativeTo: opfDirectory)
            guard let rawData = try? archive.extractData(for: resolvedPath) else {
                continue
            }

            let paragraphs = parseChapterHTML(data: rawData)
            if !paragraphs.isEmpty {
                chapters.append(EPUBChapter(id: "\(index)-\(idref)", paragraphs: paragraphs))
            }
        }

        if chapters.isEmpty {
            let fallbackParagraph = TextParagraph(
                runs: [TextRun(text: "Sem texto legível neste EPUB.", isBold: false, isItalic: false)],
                isHeading: false
            )
            chapters.append(EPUBChapter(id: "empty", paragraphs: [fallbackParagraph]))
        }

        return EPUBBook(title: resolvedTitle, chapters: chapters)
    }

    // MARK: - OPF Loading

    private nonisolated struct OPFMetadata: Sendable {
        let path: String
        let title: String?
        let coverMetaContent: String?
        let manifest: [String: ManifestItem]
        let spine: [String]
    }

    private nonisolated struct ManifestItem: Sendable {
        let href: String
        let mediaType: String
        let properties: String
    }

    private static func loadOPF(from archive: ZIPArchive) throws -> OPFMetadata {
        guard let containerData = try? archive.extractData(for: "META-INF/container.xml") else {
            throw EPUBParserError.missingContainer
        }

        let containerDelegate = ContainerXMLDelegate()
        let containerParser = XMLParser(data: containerData)
        containerParser.delegate = containerDelegate
        containerParser.parse()

        guard let opfPath = containerDelegate.rootFilePath, !opfPath.isEmpty else {
            throw EPUBParserError.missingOPFPath
        }

        let decodedOPFPath = opfPath.removingPercentEncoding ?? opfPath
        let opfData = try archive.extractData(for: decodedOPFPath)
        let opfDelegate = OPFXMLDelegate()
        let opfParser = XMLParser(data: opfData)
        opfParser.delegate = opfDelegate
        opfParser.parse()

        return OPFMetadata(
            path: decodedOPFPath,
            title: opfDelegate.title,
            coverMetaContent: opfDelegate.coverMetaContent,
            manifest: opfDelegate.manifest,
            spine: opfDelegate.spine
        )
    }

    private static func extractCoverData(from archive: ZIPArchive, opf: OPFMetadata) -> Data? {
        let opfDirectory = parentDirectory(of: opf.path)

        // 1. EPUB 3: properties="cover-image"
        for item in opf.manifest.values {
            let tokens = item.properties.lowercased().split(whereSeparator: { $0.isWhitespace })
            if tokens.contains("cover-image") {
                let path = resolveRelativePath(item.href, relativeTo: opfDirectory)
                if let data = try? archive.extractData(for: path), !data.isEmpty {
                    return data
                }
            }
        }

        // 2. EPUB 2: <meta name="cover" content="..."/>
        if let coverRef = opf.coverMetaContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           !coverRef.isEmpty {
            if let item = opf.manifest[coverRef], isImageItem(item) {
                let path = resolveRelativePath(item.href, relativeTo: opfDirectory)
                if let data = try? archive.extractData(for: path), !data.isEmpty {
                    return data
                }
            }
            if let item = opf.manifest.values.first(where: { $0.href == coverRef && isImageItem($0) }) {
                let path = resolveRelativePath(item.href, relativeTo: opfDirectory)
                if let data = try? archive.extractData(for: path), !data.isEmpty {
                    return data
                }
            }
        }

        // 3. Heuristic: image item whose id or href mentions "cover"
        for (id, item) in opf.manifest where isImageItem(item) {
            if id.lowercased().contains("cover") || item.href.lowercased().contains("cover") {
                let path = resolveRelativePath(item.href, relativeTo: opfDirectory)
                if let data = try? archive.extractData(for: path), !data.isEmpty {
                    return data
                }
            }
        }

        // 4. First spine XHTML fallback: first <img src="..."> or <image href="...">
        if let firstID = opf.spine.first,
           let firstItem = opf.manifest[firstID],
           isReadableItem(firstItem) {
            let xhtmlPath = resolveRelativePath(firstItem.href, relativeTo: opfDirectory)
            if let rawXHTML = try? archive.extractData(for: xhtmlPath),
               let html = String(data: rawXHTML, encoding: .utf8) ?? String(data: rawXHTML, encoding: .isoLatin1),
               let imageRef = firstImageReference(in: html) {
                let xhtmlDir = parentDirectory(of: xhtmlPath)
                let imagePath = resolveRelativePath(imageRef, relativeTo: xhtmlDir)
                if let data = try? archive.extractData(for: imagePath), !data.isEmpty {
                    return data
                }
            }
        }

        return nil
    }

    private static func isImageItem(_ item: ManifestItem) -> Bool {
        let type = item.mediaType.lowercased()
        if type.hasPrefix("image/") {
            return true
        }
        let lowerHref = item.href.lowercased()
        return lowerHref.hasSuffix(".jpg")
            || lowerHref.hasSuffix(".jpeg")
            || lowerHref.hasSuffix(".png")
            || lowerHref.hasSuffix(".webp")
            || lowerHref.hasSuffix(".gif")
    }

    private static func firstImageReference(in html: String) -> String? {
        let patterns = [
            "(?is)<img\\b[^>]*?\\bsrc\\s*=\\s*[\"']([^\"']+)[\"']",
            "(?is)<image\\b[^>]*?\\b(?:xlink:)?href\\s*=\\s*[\"']([^\"']+)[\"']"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, range: range),
               match.numberOfRanges >= 2,
               let captureRange = Range(match.range(at: 1), in: html) {
                let value = String(html[captureRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    private static func isReadableItem(_ item: ManifestItem) -> Bool {
        let type = item.mediaType.lowercased()
        if type == "application/xhtml+xml" || type == "text/html" {
            return true
        }
        let lowerHref = item.href.lowercased()
        return lowerHref.hasSuffix(".xhtml") || lowerHref.hasSuffix(".html") || lowerHref.hasSuffix(".htm")
    }

    private static func parentDirectory(of path: String) -> String {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        guard let slashIndex = normalized.lastIndex(of: "/") else {
            return ""
        }
        return String(normalized[..<slashIndex])
    }

    private static func resolveRelativePath(_ href: String, relativeTo baseDirectory: String) -> String {
        let withoutFragment = href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? href
        let decoded = withoutFragment.removingPercentEncoding ?? withoutFragment
        let combined: String
        if decoded.hasPrefix("/") {
            combined = String(decoded.dropFirst())
        } else if baseDirectory.isEmpty {
            combined = decoded
        } else {
            combined = "\(baseDirectory)/\(decoded)"
        }

        var parts: [String] = []
        for component in combined.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if component == "." || component.isEmpty {
                continue
            } else if component == ".." {
                if !parts.isEmpty {
                    parts.removeLast()
                }
            } else {
                parts.append(String(component))
            }
        }
        return parts.joined(separator: "/")
    }

    // MARK: - XHTML / HTML Parsing

    private static func parseChapterHTML(data: Data) -> [TextParagraph] {
        let rawString = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        guard !rawString.isEmpty else { return [] }

        let sanitized = preprocessXHTML(rawString)
        if let sanitizedData = sanitized.data(using: .utf8) {
            let delegate = XHTMLDelegate()
            let parser = XMLParser(data: sanitizedData)
            parser.delegate = delegate
            parser.shouldProcessNamespaces = false
            parser.shouldReportNamespacePrefixes = false
            parser.shouldResolveExternalEntities = false
            if parser.parse(), !delegate.paragraphs.isEmpty {
                return delegate.paragraphs
            }
        }

        return fallbackParseHTML(rawString)
    }

    private static func preprocessXHTML(_ input: String) -> String {
        var result = stripDoctype(input)
        result = replaceNamedEntities(result, includeXMLBuiltins: false)
        return result
    }

    private static func stripDoctype(_ input: String) -> String {
        guard let startRange = input.range(of: "<!DOCTYPE", options: .caseInsensitive) else {
            return input
        }
        var result = ""
        var cursor = input.startIndex
        var searchStart = startRange.lowerBound

        while let range = input.range(of: "<!DOCTYPE", options: .caseInsensitive, range: searchStart..<input.endIndex) {
            result.append(contentsOf: input[cursor..<range.lowerBound])
            var idx = range.upperBound
            var bracketDepth = 0
            while idx < input.endIndex {
                let ch = input[idx]
                if ch == "[" {
                    bracketDepth += 1
                } else if ch == "]" {
                    bracketDepth = max(0, bracketDepth - 1)
                } else if ch == ">" && bracketDepth == 0 {
                    idx = input.index(after: idx)
                    break
                }
                idx = input.index(after: idx)
            }
            cursor = idx
            searchStart = idx
        }
        result.append(contentsOf: input[cursor..<input.endIndex])
        return result
    }

    private static func fallbackParseHTML(_ input: String) -> [TextParagraph] {
        var cleaned = input
        let removableBlocks = [
            "(?is)<head\\b[^>]*>.*?</head>",
            "(?is)<style\\b[^>]*>.*?</style>",
            "(?is)<script\\b[^>]*>.*?</script>",
            "(?is)<svg\\b[^>]*>.*?</svg>",
            "(?is)<!--.*?-->"
        ]
        for pattern in removableBlocks {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }

        cleaned = cleaned.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(
            of: "(?i)</?(?:p|div|blockquote|li|h[1-6]|dt|dd|pre|tr|section|article)\\b[^>]*>",
            with: "\n\n",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        cleaned = replaceNamedEntities(cleaned, includeXMLBuiltins: true)
        cleaned = decodeNumericEntities(cleaned)

        let rawBlocks = cleaned.components(separatedBy: "\n\n")
        var paragraphs: [TextParagraph] = []
        for block in rawBlocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { collapseWhitespace($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let joined = lines.joined(separator: "\n")
            if !joined.isEmpty {
                paragraphs.append(
                    TextParagraph(
                        runs: [TextRun(text: joined, isBold: false, isItalic: false)],
                        isHeading: false
                    )
                )
            }
        }
        return paragraphs
    }

    fileprivate static func collapseWhitespace(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var lastWasSpace = false
        for scalar in text.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar == "\u{000C}" {
                if !lastWasSpace {
                    output.append(" ")
                    lastWasSpace = true
                }
            } else {
                output.unicodeScalars.append(scalar)
                lastWasSpace = false
            }
        }
        return output
    }

    private static let htmlEntities: [String: String] = [
        "nbsp": "\u{00A0}",
        "mdash": "\u{2014}",
        "ndash": "\u{2013}",
        "hellip": "\u{2026}",
        "ldquo": "\u{201C}",
        "rdquo": "\u{201D}",
        "lsquo": "\u{2018}",
        "rsquo": "\u{2019}",
        "laquo": "\u{00AB}",
        "raquo": "\u{00BB}",
        "copy": "\u{00A9}",
        "reg": "\u{00AE}",
        "trade": "\u{2122}",
        "times": "\u{00D7}",
        "divide": "\u{00F7}",
        "plusmn": "\u{00B1}",
        "deg": "\u{00B0}",
        "sect": "\u{00A7}",
        "para": "\u{00B6}",
        "middot": "\u{00B7}",
        "bull": "\u{2022}",
        "iexcl": "\u{00A1}",
        "iquest": "\u{00BF}",
        "ordf": "\u{00AA}",
        "ordm": "\u{00BA}",
        "euro": "\u{20AC}",
        "pound": "\u{00A3}",
        "yen": "\u{00A5}",
        "cent": "\u{00A2}",
        "frac12": "\u{00BD}",
        "frac14": "\u{00BC}",
        "frac34": "\u{00BE}",
        "thinsp": "\u{2009}",
        "ensp": "\u{2002}",
        "emsp": "\u{2003}",
        "shy": "",
        "szlig": "\u{00DF}",
        "aelig": "\u{00E6}",
        "AElig": "\u{00C6}",
        "oelig": "\u{0153}",
        "OElig": "\u{0152}",
        "aacute": "\u{00E1}",
        "eacute": "\u{00E9}",
        "iacute": "\u{00ED}",
        "oacute": "\u{00F3}",
        "uacute": "\u{00FA}",
        "Aacute": "\u{00C1}",
        "Eacute": "\u{00C9}",
        "Iacute": "\u{00CD}",
        "Oacute": "\u{00D3}",
        "Uacute": "\u{00DA}",
        "agrave": "\u{00E0}",
        "egrave": "\u{00E8}",
        "igrave": "\u{00EC}",
        "ograve": "\u{00F2}",
        "ugrave": "\u{00F9}",
        "Agrave": "\u{00C0}",
        "Egrave": "\u{00C8}",
        "Igrave": "\u{00CC}",
        "Ograve": "\u{00D2}",
        "Ugrave": "\u{00D9}",
        "acirc": "\u{00E2}",
        "ecirc": "\u{00EA}",
        "icirc": "\u{00EE}",
        "ocirc": "\u{00F4}",
        "ucirc": "\u{00FB}",
        "Acirc": "\u{00C2}",
        "Ecirc": "\u{00CA}",
        "Icirc": "\u{00CE}",
        "Ocirc": "\u{00D4}",
        "Ucirc": "\u{00DB}",
        "atilde": "\u{00E3}",
        "otilde": "\u{00F5}",
        "ntilde": "\u{00F1}",
        "Atilde": "\u{00C3}",
        "Otilde": "\u{00D5}",
        "Ntilde": "\u{00D1}",
        "auml": "\u{00E4}",
        "euml": "\u{00EB}",
        "iuml": "\u{00EF}",
        "ouml": "\u{00F6}",
        "uuml": "\u{00FC}",
        "yuml": "\u{00FF}",
        "Auml": "\u{00C4}",
        "Euml": "\u{00CB}",
        "Iuml": "\u{00CF}",
        "Ouml": "\u{00D6}",
        "Uuml": "\u{00DC}",
        "ccedil": "\u{00E7}",
        "Ccedil": "\u{00C7}",
        "yacute": "\u{00FD}",
        "Yacute": "\u{00DD}"
    ]

    private static let xmlBuiltinEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'"
    ]

    private static func replaceNamedEntities(_ input: String, includeXMLBuiltins: Bool) -> String {
        guard input.contains("&") else { return input }
        var output = ""
        output.reserveCapacity(input.count)
        var index = input.startIndex

        while index < input.endIndex {
            if input[index] == "&" {
                let searchEnd = input.index(index, offsetBy: 12, limitedBy: input.endIndex) ?? input.endIndex
                if let semi = input[input.index(after: index)..<searchEnd].firstIndex(of: ";") {
                    let entityName = String(input[input.index(after: index)..<semi])
                    if let replacement = htmlEntities[entityName] {
                        output.append(replacement)
                        index = input.index(after: semi)
                        continue
                    } else if includeXMLBuiltins, let replacement = xmlBuiltinEntities[entityName] {
                        output.append(replacement)
                        index = input.index(after: semi)
                        continue
                    }
                }
            }
            output.append(input[index])
            index = input.index(after: index)
        }
        return output
    }

    private static func decodeNumericEntities(_ input: String) -> String {
        guard input.contains("&#") else { return input }
        var output = ""
        output.reserveCapacity(input.count)
        var index = input.startIndex

        while index < input.endIndex {
            if input[index] == "&",
               case let next = input.index(after: index),
               next < input.endIndex,
               input[next] == "#" {
                let searchEnd = input.index(index, offsetBy: 12, limitedBy: input.endIndex) ?? input.endIndex
                if let semi = input[input.index(after: next)..<searchEnd].firstIndex(of: ";") {
                    let token = input[input.index(after: next)..<semi]
                    let scalarValue: UInt32?
                    if token.hasPrefix("x") || token.hasPrefix("X") {
                        scalarValue = UInt32(token.dropFirst(), radix: 16)
                    } else {
                        scalarValue = UInt32(token, radix: 10)
                    }
                    if let value = scalarValue, let scalar = UnicodeScalar(value) {
                        output.unicodeScalars.append(scalar)
                        index = input.index(after: semi)
                        continue
                    }
                }
            }
            output.append(input[index])
            index = input.index(after: index)
        }
        return output
    }

    // MARK: - XML Delegates

    private nonisolated final class ContainerXMLDelegate: NSObject, XMLParserDelegate {
        var rootFilePath: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if elementName.lowercased() == "rootfile" || elementName.lowercased().hasSuffix(":rootfile") {
                if let fullPath = attributeDict["full-path"], !fullPath.isEmpty {
                    rootFilePath = fullPath
                }
            }
        }
    }

    private nonisolated final class OPFXMLDelegate: NSObject, XMLParserDelegate {
        var title: String?
        var coverMetaContent: String?
        var manifest: [String: ManifestItem] = [:]
        var spine: [String] = []

        private var inMetadata = false
        private var inTitle = false
        private var currentTitle = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let lower = elementName.lowercased()
            if lower == "metadata" || lower.hasSuffix(":metadata") {
                inMetadata = true
            } else if inMetadata && (lower == "dc:title" || lower.hasSuffix(":title") || lower == "title") {
                inTitle = true
                currentTitle = ""
            } else if lower == "meta" || lower.hasSuffix(":meta") {
                let name = attributeDict["name"]?.lowercased()
                let content = attributeDict["content"]
                if name == "cover", let content, !content.isEmpty, coverMetaContent == nil {
                    coverMetaContent = content
                }
            } else if lower == "item" || lower.hasSuffix(":item") {
                if let id = attributeDict["id"], let href = attributeDict["href"] {
                    manifest[id] = ManifestItem(
                        href: href,
                        mediaType: attributeDict["media-type"] ?? "",
                        properties: attributeDict["properties"] ?? ""
                    )
                }
            } else if lower == "itemref" || lower.hasSuffix(":itemref") {
                if let idref = attributeDict["idref"] {
                    spine.append(idref)
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTitle {
                currentTitle.append(string)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let lower = elementName.lowercased()
            if inTitle && (lower == "dc:title" || lower.hasSuffix(":title") || lower == "title") {
                inTitle = false
                let trimmed = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && title == nil {
                    title = trimmed
                }
            } else if lower == "metadata" || lower.hasSuffix(":metadata") {
                inMetadata = false
            }
        }
    }

    private nonisolated final class XHTMLDelegate: NSObject, XMLParserDelegate {
        private static let ignoredTags: Set<String> = ["head", "style", "script", "title", "svg"]
        private static let blockTags: Set<String> = [
            "p", "div", "blockquote", "li", "h1", "h2", "h3", "h4", "h5", "h6", "dt", "dd", "pre"
        ]
        private static let headingTags: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
        private static let boldTags: Set<String> = ["b", "strong"]
        private static let italicTags: Set<String> = ["i", "em", "cite", "dfn"]

        var paragraphs: [TextParagraph] = []

        private var ignoredDepth = 0
        private var sawBody = false
        private var bodyDepth = 0
        private var boldDepth = 0
        private var italicDepth = 0
        private var headingDepth = 0
        private var currentRuns: [TextRun] = []

        private var canCollect: Bool {
            if ignoredDepth > 0 { return false }
            return !sawBody || bodyDepth > 0
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let tag = Self.localName(elementName)

            if tag == "body" {
                sawBody = true
                bodyDepth += 1
                return
            }

            if Self.ignoredTags.contains(tag) {
                ignoredDepth += 1
                return
            }

            guard canCollect else { return }

            if Self.blockTags.contains(tag) {
                flushParagraph()
                if Self.headingTags.contains(tag) {
                    headingDepth += 1
                }
            } else if tag == "br" {
                appendRun(text: "\n", isBold: boldDepth > 0, isItalic: italicDepth > 0)
            } else if Self.boldTags.contains(tag) {
                boldDepth += 1
            } else if Self.italicTags.contains(tag) {
                italicDepth += 1
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard canCollect, !string.isEmpty else { return }
            let collapsed = EPUBParser.collapseWhitespace(string)
            guard !collapsed.isEmpty else { return }
            appendRun(text: collapsed, isBold: boldDepth > 0, isItalic: italicDepth > 0)
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let tag = Self.localName(elementName)

            if tag == "body" {
                flushParagraph()
                bodyDepth = max(0, bodyDepth - 1)
                return
            }

            if Self.ignoredTags.contains(tag) {
                ignoredDepth = max(0, ignoredDepth - 1)
                return
            }

            guard canCollect else { return }

            if Self.blockTags.contains(tag) {
                flushParagraph()
                if Self.headingTags.contains(tag) {
                    headingDepth = max(0, headingDepth - 1)
                }
            } else if Self.boldTags.contains(tag) {
                boldDepth = max(0, boldDepth - 1)
            } else if Self.italicTags.contains(tag) {
                italicDepth = max(0, italicDepth - 1)
            }
        }

        func parserDidEndDocument(_ parser: XMLParser) {
            flushParagraph()
        }

        private func appendRun(text: String, isBold: Bool, isItalic: Bool) {
            guard !text.isEmpty else { return }

            var textToAppend = text
            if let last = currentRuns.last {
                let lastEndsWithSpaceOrNewline = last.text.hasSuffix(" ") || last.text.hasSuffix("\n")
                if lastEndsWithSpaceOrNewline && textToAppend.hasPrefix(" ") {
                    textToAppend = String(textToAppend.dropFirst())
                }
            } else if textToAppend.hasPrefix(" ") {
                textToAppend = String(textToAppend.dropFirst())
            }

            guard !textToAppend.isEmpty else { return }

            if let last = currentRuns.last, last.isBold == isBold && last.isItalic == isItalic {
                currentRuns[currentRuns.count - 1] = TextRun(
                    text: last.text + textToAppend,
                    isBold: isBold,
                    isItalic: isItalic
                )
            } else {
                currentRuns.append(TextRun(text: textToAppend, isBold: isBold, isItalic: isItalic))
            }
        }

        private func flushParagraph() {
            guard !currentRuns.isEmpty else { return }

            var trimmedRuns = currentRuns
            currentRuns.removeAll(keepingCapacity: true)

            // Trim leading whitespace/newlines
            while let first = trimmedRuns.first {
                let stripped = stripLeadingWhitespace(first.text)
                if stripped.isEmpty {
                    trimmedRuns.removeFirst()
                } else {
                    trimmedRuns[0] = TextRun(text: stripped, isBold: first.isBold, isItalic: first.isItalic)
                    break
                }
            }

            // Trim trailing whitespace/newlines
            while let last = trimmedRuns.last {
                let stripped = stripTrailingWhitespace(last.text)
                if stripped.isEmpty {
                    trimmedRuns.removeLast()
                } else {
                    trimmedRuns[trimmedRuns.count - 1] = TextRun(
                        text: stripped,
                        isBold: last.isBold,
                        isItalic: last.isItalic
                    )
                    break
                }
            }

            guard !trimmedRuns.isEmpty else { return }
            paragraphs.append(TextParagraph(runs: trimmedRuns, isHeading: headingDepth > 0))
        }

        private func stripLeadingWhitespace(_ text: String) -> String {
            var index = text.startIndex
            while index < text.endIndex && (text[index] == " " || text[index] == "\n" || text[index] == "\t") {
                index = text.index(after: index)
            }
            return String(text[index...])
        }

        private func stripTrailingWhitespace(_ text: String) -> String {
            var end = text.endIndex
            while end > text.startIndex {
                let prev = text.index(before: end)
                if text[prev] == " " || text[prev] == "\n" || text[prev] == "\t" {
                    end = prev
                } else {
                    break
                }
            }
            return String(text[..<end])
        }

        private static func localName(_ elementName: String) -> String {
            let lower = elementName.lowercased()
            if let colon = lower.lastIndex(of: ":") {
                return String(lower[lower.index(after: colon)...])
            }
            return lower
        }
    }
}
