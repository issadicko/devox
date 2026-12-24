import Foundation

/// Lit une commande cURL et la réécrit dans un autre langage.
public enum Curl {
    public enum Language: String, CaseIterable { case javascript, python, java }

    struct Field: Equatable { let name: String, value: String, isFile: Bool }
    enum Body: Equatable { case none, text(String), file(String), form([Field]) }

    struct Request: Equatable {
        var method = "GET"
        var url = ""
        var headers: [(name: String, value: String)] = []
        var body = Body.none
        var user: (name: String, password: String)?
        var isInsecure = false, followsRedirects = false
        var timeout: Double?
        var notes: [String] = []

        func header(_ name: String) -> String? { headers.first { $0.name.lowercased() == name.lowercased() }?.value }
        var isJSON: Bool { header("Content-Type")?.lowercased().contains("json") ?? false }

        static func == (a: Request, b: Request) -> Bool {
            a.method == b.method && a.url == b.url && a.body == b.body && a.notes == b.notes
                && a.headers.map(\.name) == b.headers.map(\.name) && a.headers.map(\.value) == b.headers.map(\.value)
        }
    }

    // MARK: Lecture du shell

    /// Découpe la commande comme le ferait bash. Les variables `$NOM` restent telles quelles.
    static func words(_ text: String) throws -> [String] {
        let source = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var words: [String] = [], word = "", isOpen = false, i = 0
        func close() { if isOpen { words.append(word) }; word = ""; isOpen = false }
        while i < source.count {
            let c = source[i]
            switch c {
            case " ", "\t": close(); i += 1
            // Un second ordre commence ici : seul le premier compte.
            case "\n", ";", "|", "&", ">", "<":
                close()
                if words.isEmpty { i += 1; continue }
                return words
            case "#" where !isOpen: while i < source.count, source[i] != "\n" { i += 1 }
            case "\\":
                if i + 1 < source.count, source[i + 1] != "\n" { word.append(source[i + 1]); isOpen = true }
                i += 2
            case "'":
                guard let end = source[(i + 1)...].firstIndex(of: "'") else { throw ToolError("Une apostrophe n'est pas fermée dans la commande.") }
                word += String(source[(i + 1)..<end]); isOpen = true
                i = end + 1
            case "\"":
                i += 1; isOpen = true
                while i < source.count, source[i] != "\"" {
                    if source[i] == "\\", i + 1 < source.count, "\"\\$`\n".contains(source[i + 1]) {
                        if source[i + 1] != "\n" { word.append(source[i + 1]) }
                        i += 2
                    } else { word.append(source[i]); i += 1 }
                }
                guard i < source.count else { throw ToolError("Un guillemet n'est pas fermé dans la commande.") }
                i += 1
            case "$" where i + 1 < source.count && source[i + 1] == "'":
                // $'…' : Chrome utilise cette forme dès que le corps contient une apostrophe ou un accent.
                var raw = "", j = i + 2
                while j < source.count, source[j] != "'" {
                    raw.append(source[j])
                    if source[j] == "\\", j + 1 < source.count { raw.append(source[j + 1]); j += 1 }
                    j += 1
                }
                guard j < source.count else { throw ToolError("Une apostrophe n'est pas fermée dans la commande.") }
                word += JSONText.unescape(raw.replacingOccurrences(of: #"(?<!\\)((?:\\\\)*)\\x"#, with: #"$1\\u00"#, options: .regularExpression)); isOpen = true
                i = j + 1
            default: word.append(c); isOpen = true; i += 1
            }
        }
        close()
        return words
    }

    static func parse(_ text: String) throws -> Request {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("$ ") { text = String(text.dropFirst(2)) }
        var arguments = try words(text)
        guard arguments.first == "curl" || arguments.first?.hasSuffix("/curl") == true else { throw ToolError("La commande doit commencer par curl.") }
        arguments.removeFirst()

        var request = Request(), method: String?, data: [String] = [], dataFile: String?, form: [Field] = [], sendsAsQuery = false, isHead = false, isJSON = false
        /// Options sans effet sur la requête, avec puis sans argument.
        let ignoredWithValue: Set<String> = ["-o", "--output", "-w", "--write-out", "-c", "--cookie-jar", "--retry", "--retry-delay",
                                             "--retry-max-time", "--connect-timeout", "-D", "--dump-header", "--limit-rate", "--stderr", "--trace", "--trace-ascii"]
        let ignored: Set<String> = ["-s", "--silent", "-S", "--show-error", "-v", "--verbose", "-i", "--include", "-f", "--fail", "--fail-with-body", "-#",
                                    "--progress-bar", "-N", "--no-buffer", "--compressed", "-g", "--globoff", "-O", "--remote-name", "--http1.1", "--http2",
                                    "-4", "-6", "--ipv4", "--ipv6", "--no-progress-meter", "-1", "--tlsv1.2", "--tlsv1.3", "-J", "--remote-header-name"]
        let unsupportedWithValue: Set<String> = ["-x", "--proxy", "-E", "--cert", "--key", "--cacert", "--capath", "--resolve", "-T", "--upload-file",
                                                 "-K", "--config", "-U", "--proxy-user", "--unix-socket", "--interface", "-r", "--range", "--aws-sigv4", "--oauth2-bearer"]
        let shortWithValue = Set("XHdFubAemowcDxETKUr")

        // « -sXPOST » devient -s -X POST.
        var queue: [String] = [], isOptionValue = false
        for argument in arguments {
            guard !isOptionValue, argument.hasPrefix("-"), !argument.hasPrefix("--"), argument.count > 2 else {
                queue.append(argument)
                isOptionValue = !isOptionValue && (argument.count == 2 && argument.first == "-" && shortWithValue.contains(argument.last!)
                    || argument.hasPrefix("--") && takesValue(argument, ignoredWithValue.union(unsupportedWithValue)))
                continue
            }
            let letters = Array(argument.dropFirst())
            for (index, letter) in letters.enumerated() {
                queue.append("-\(letter)")
                if shortWithValue.contains(letter) {
                    if index + 1 < letters.count { queue.append(String(letters[(index + 1)...])) } else { isOptionValue = true }
                    break
                }
            }
        }

        var index = 0
        func value(_ option: String) throws -> String {
            index += 1
            guard index < queue.count else { throw ToolError("L'option \(option) attend une valeur.") }
            return queue[index]
        }
        while index < queue.count {
            let option = queue[index]
            switch option {
            case "-X", "--request": method = try value(option).uppercased()
            case "-H", "--header":
                let header = try value(option)
                guard let colon = header.firstIndex(of: ":") else { continue }
                let content = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                // « Accept: » sans valeur demande à curl de ne pas envoyer cet en-tête.
                if !content.isEmpty { request.headers.append((header[..<colon].trimmingCharacters(in: .whitespaces), content)) }
            case "-d", "--data", "--data-ascii", "--data-binary", "--json":
                let content = try value(option)
                if option == "--json" { isJSON = true }
                if content.hasPrefix("@") { dataFile = String(content.dropFirst()) } else { data.append(content) }
            case "--data-raw": data.append(try value(option))
            case "--data-urlencode":
                let content = try value(option)
                if let equal = content.firstIndex(of: "=") {
                    let name = content[..<equal], encoded = URLCodec.encode(String(content[content.index(after: equal)...]), plusForSpace: true)
                    data.append(name.isEmpty ? encoded : "\(name)=\(encoded)")
                } else if content.contains("@") {
                    request.notes.append("Le fichier de --data-urlencode n'est pas repris.")
                } else { data.append(URLCodec.encode(content, plusForSpace: true)) }
            case "-F", "--form", "--form-string":
                let content = try value(option)
                guard let equal = content.firstIndex(of: "=") else { throw ToolError("Le champ « \(content) » doit s'écrire nom=valeur.") }
                var text = String(content[content.index(after: equal)...])
                let isFile = option != "--form-string" && text.hasPrefix("@")
                // « @photo.png;type=image/png » : le type est laissé au client.
                if isFile { text = String(text.dropFirst().prefix { $0 != ";" }) }
                form.append(Field(name: String(content[..<equal]), value: text, isFile: isFile))
            case "-u", "--user":
                let parts = try value(option).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                request.user = (parts[0], parts.count > 1 ? parts[1] : "")
                if parts.count == 1 { request.notes.append("Le mot de passe manque : curl le demande au clavier.") }
            case "-b", "--cookie":
                let cookie = try value(option)
                if cookie.contains("=") { request.headers.append(("Cookie", cookie)) } else { request.notes.append("Le fichier de cookies n'est pas repris.") }
            case "-A", "--user-agent": request.headers.append(("User-Agent", try value(option)))
            case "-e", "--referer": request.headers.append(("Referer", try value(option)))
            case "-m", "--max-time": request.timeout = Double(try value(option))
            case "--url": request.url = try value(option)
            case "-G", "--get": sendsAsQuery = true
            case "-I", "--head": isHead = true
            case "-k", "--insecure": request.isInsecure = true
            case "-L", "--location", "--location-trusted": request.followsRedirects = true
            default:
                if ignoredWithValue.contains(option) { _ = try value(option) }
                else if unsupportedWithValue.contains(option) { _ = try value(option); request.notes.append("L'option \(option) n'est pas reprise.") }
                else if ignored.contains(option) { break }
                else if option.hasPrefix("-"), option.count > 1 { request.notes.append("L'option \(option) n'est pas reprise.") }
                else if request.url.isEmpty { request.url = option }
                else { request.notes.append("Seule la première URL est reprise.") }
            }
            index += 1
        }

        guard !request.url.isEmpty else { throw ToolError("La commande ne contient pas d'URL.") }
        // curl utilise HTTP si l'URL n'a pas de schéma.
        if !request.url.contains("://") { request.url = "http://" + request.url }
        // --json concatène ses valeurs, -d les joint avec « & ».
        let content = data.joined(separator: isJSON ? "" : "&")
        if sendsAsQuery {
            if !content.isEmpty {
                let parts = request.url.split(separator: "#", maxSplits: 1).map(String.init)
                request.url = parts[0] + (parts[0].contains("?") ? "&" : "?") + content + (parts.count > 1 ? "#" + parts[1] : "")
            }
        } else if !form.isEmpty { request.body = .form(form) }
        else if let dataFile {
            if !data.isEmpty { throw ToolError("Mélanger un fichier et du texte dans le corps n'est pas pris en charge.") }
            request.body = .file(dataFile)
        } else if !data.isEmpty { request.body = .text(content) }

        if isJSON {
            if request.header("Content-Type") == nil { request.headers.append(("Content-Type", "application/json")) }
            if request.header("Accept") == nil { request.headers.append(("Accept", "application/json")) }
        }
        switch request.body {
        case .text, .file: if request.header("Content-Type") == nil { request.headers.append(("Content-Type", "application/x-www-form-urlencoded")) }
        // Le client écrit lui-même ce type, avec le séparateur du formulaire.
        case .form: request.headers.removeAll { $0.name.lowercased() == "content-type" }
        case .none: break
        }
        request.headers.removeAll { $0.name.lowercased() == "content-length" }
        request.method = method ?? (isHead ? "HEAD" : request.body == .none ? "GET" : "POST")
        return request
    }

    private static func takesValue(_ option: String, _ others: Set<String>) -> Bool {
        others.contains(option) || ["--request", "--header", "--data", "--data-ascii", "--data-binary", "--data-raw", "--data-urlencode", "--json", "--form",
                                    "--form-string", "--user", "--cookie", "--user-agent", "--referer", "--max-time", "--url"].contains(option)
    }

    // MARK: Écriture

    public static func generate(_ text: String, language: Language) throws -> (code: String, notes: [String]) {
        let request = try parse(text)
        switch language {
        case .javascript: return javascript(request)
        case .python: return python(request)
        case .java: return try java(request)
        }
    }

    /// Les échappements de JSON sont valides dans les trois langages.
    private static func quote(_ text: String) -> String { "\"\(JSONText.escape(text))\"" }

    private static func basic(_ user: (name: String, password: String)) -> String {
        "Basic " + Base64Codec.encode("\(user.name):\(user.password)", urlSafe: false)
    }

    private static func json(_ request: Request) -> JSONValue? {
        guard request.isJSON, case .text(let text) = request.body, let value = try? JSONValue.parse(text) else { return nil }
        switch value {
        case .object, .array: return value
        default: return nil
        }
    }

    private static func literal(_ value: JSONValue, _ indent: Int, python: Bool) -> String {
        let pad = String(repeating: " ", count: indent), step = python ? 4 : 2, inner = String(repeating: " ", count: indent + step)
        switch value {
        case .null: return python ? "None" : "null"
        case .bool(let value): return python ? (value ? "True" : "False") : "\(value)"
        case .number(let raw): return raw
        case .string(let raw): return quote(JSONText.unescape(raw))
        case .array(let items):
            if items.isEmpty { return "[]" }
            return "[\n" + items.map { inner + literal($0, indent + step, python: python) + ",\n" }.joined() + pad + "]"
        case .object(let members):
            if members.isEmpty { return "{}" }
            return "{\n" + members.map { inner + quote($0.key) + ": " + literal($0.value, indent + step, python: python) + ",\n" }.joined() + pad + "}"
        }
    }

    /// JavaScript arrondit au-delà de 15 chiffres, et `__proto__` y a un sens spécial : ces corps restent en texte.
    private static func isSafeInJavaScript(_ value: JSONValue) -> Bool {
        switch value {
        case .number(let raw): return raw.filter(\.isNumber).count <= 15
        case .array(let items): return items.allSatisfy(isSafeInJavaScript)
        case .object(let members): return members.allSatisfy { $0.key != "__proto__" && isSafeInJavaScript($0.value) }
        default: return true
        }
    }

    private static func javascript(_ request: Request) -> (String, [String]) {
        var notes = request.notes, before = "", options: [String] = [], headers = request.headers
        if request.method != "GET" { options.append("method: \(quote(request.method))") }
        if let user = request.user { headers.append(("Authorization", basic(user))) }
        if !headers.isEmpty {
            options.append("headers: {\n" + headers.map { "    \(quote($0.name)): \(quote($0.value)),\n" }.joined() + "  }")
        }
        switch request.body {
        case .none: break
        case .text(let text):
            if let value = json(request), isSafeInJavaScript(value) { options.append("body: JSON.stringify(\(literal(value, 2, python: false)))") }
            else { options.append("body: \(quote(text))") }
        case .file(let path):
            before = "import { readFile } from \"node:fs/promises\";\n\n"
            options.append("body: await readFile(\(quote(path)))")
        case .form(let fields):
            if fields.contains(where: \.isFile) { before = "import { openAsBlob } from \"node:fs\";\n\n" }
            before += "const form = new FormData();\n" + fields.map { field in
                let name = (field.value as NSString).lastPathComponent
                return field.isFile ? "form.append(\(quote(field.name)), await openAsBlob(\(quote(field.value))), \(quote(name)));\n"
                    : "form.append(\(quote(field.name)), \(quote(field.value)));\n"
            }.joined() + "\n"
            options.append("body: form")
        }
        if before.contains("node:") { notes.append("La lecture de fichier demande Node.js 20 ou plus récent.") }
        if let timeout = request.timeout { options.append("signal: AbortSignal.timeout(\(Int(timeout * 1000)))") }
        if request.isInsecure { notes.append("fetch ne sait pas ignorer un certificat invalide (-k).") }
        if request.header("Cookie") != nil { notes.append("Un navigateur ignore l'en-tête Cookie. Node.js l'envoie.") }
        let arguments = options.isEmpty ? "" : ", {\n" + options.map { "  \($0),\n" }.joined() + "}"
        return (before + "const response = await fetch(\(quote(request.url))\(arguments));\nconsole.log(response.status, await response.text());", notes)
    }

    private static func python(_ request: Request) -> (String, [String]) {
        var arguments = [quote(request.url)], lines = ["import requests", ""], headers = request.headers
        // requests encode auth=(…) en Latin-1, curl en UTF-8 : avec un accent, le mot de passe serait refusé.
        let usesHeader = request.user.map { !($0.name + $0.password).allSatisfy(\.isASCII) } ?? false
        if let user = request.user, usesHeader { headers.append(("Authorization", basic(user))) }
        if !headers.isEmpty {
            arguments.append("headers={\n" + headers.map { "        \(quote($0.name)): \(quote($0.value)),\n" }.joined() + "    }")
        }
        switch request.body {
        case .none: break
        case .text(let text):
            if let value = json(request) { arguments.append("json=\(literal(value, 4, python: true))") }
            // Sans encode(), requests refuse un accent dans le corps.
            else { arguments.append("data=\(quote(text))" + (text.allSatisfy(\.isASCII) ? "" : ".encode()")) }
        case .file(let path): arguments.append("data=open(\(quote(path)), \"rb\")")
        case .form(let fields):
            // (None, valeur) force un champ simple à rester dans le formulaire multipart.
            arguments.append("files=[\n" + fields.map { field in
                "        (\(quote(field.name)), \(field.isFile ? "open(\(quote(field.value)), \"rb\")" : "(None, \(quote(field.value)))")),\n"
            }.joined() + "    ]")
        }
        if let user = request.user, !usesHeader { arguments.append("auth=(\(quote(user.name)), \(quote(user.password)))") }
        if request.isInsecure { arguments.append("verify=False") }
        if let timeout = request.timeout { arguments.append("timeout=\(timeout == timeout.rounded() ? String(Int(timeout)) : String(timeout))") }

        let known = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].contains(request.method)
        let call = known ? "requests.\(request.method.lowercased())(" : "requests.request("
        if !known { arguments.insert(quote(request.method), at: 0) }
        lines.append(arguments.count == 1 ? "response = \(call)\(arguments[0]))" : "response = \(call)\n" + arguments.map { "    \($0),\n" }.joined() + ")")
        lines.append("print(response.status_code, response.text)")
        return (lines.joined(separator: "\n"), request.notes)
    }

    private static func java(_ request: Request) throws -> (String, [String]) {
        var notes = request.notes, imports = ["java.net.URI", "java.net.http.HttpClient", "java.net.http.HttpRequest", "java.net.http.HttpResponse"]
        // HttpClient lève une exception si le code fixe ces en-têtes.
        let restricted: Set<String> = ["connection", "expect", "host", "upgrade"]
        var headers = request.headers.filter { header in
            let name = header.name.lowercased()
            if restricted.contains(name) { notes.append("Java interdit l'en-tête \(header.name) : il est retiré."); return false }
            if name == "accept-encoding" { notes.append("Accept-Encoding est retiré : Java ne décompresse pas la réponse."); return false }
            return true
        }
        if let user = request.user { headers.append(("Authorization", basic(user))) }

        // URI.create refuse les caractères que curl envoie tels quels.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%")
        var builder = [".uri(URI.create(\(quote(request.url.addingPercentEncoding(withAllowedCharacters: allowed) ?? request.url))))"]
        builder += headers.map { ".header(\(quote($0.name)), \(quote($0.value)))" }
        if let timeout = request.timeout { imports.append("java.time.Duration"); builder.append(".timeout(Duration.ofMillis(\(Int(timeout * 1000))))") }
        let publisher: String
        switch request.body {
        case .none: publisher = "HttpRequest.BodyPublishers.noBody()"
        case .text(let text): publisher = "HttpRequest.BodyPublishers.ofString(\(quote(text)))"
        case .file(let path): imports.append("java.nio.file.Path"); publisher = "HttpRequest.BodyPublishers.ofFile(Path.of(\(quote(path))))"
        case .form: throw ToolError("Le HttpClient de Java n'envoie pas de formulaire multipart (-F). Choisis JavaScript ou Python.")
        }
        builder.append(request.method == "GET" && request.body == .none ? ".GET()" : ".method(\(quote(request.method)), \(publisher))")
        builder.append(".build();")
        if request.isInsecure { notes.append("Ignorer un certificat invalide (-k) demande un SSLContext en Java.") }

        let client = request.followsRedirects ? "HttpClient.newBuilder().followRedirects(HttpClient.Redirect.NORMAL).build()" : "HttpClient.newHttpClient()"
        return ((imports.sorted().map { "import \($0);" } + ["", "HttpClient client = \(client);", "HttpRequest request = HttpRequest.newBuilder()"]
                 + builder.map { "    \($0)" }
                 + ["HttpResponse<String> response = client.send(request, HttpResponse.BodyHandlers.ofString());",
                    "System.out.println(response.statusCode() + \" \" + response.body());"]).joined(separator: "\n"), notes)
    }
}
