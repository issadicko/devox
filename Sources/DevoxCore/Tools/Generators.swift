import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Le tirage par défaut de Swift lit le générateur cryptographique du système : il convient aux secrets.
public enum Generators {
    // MARK: Identifiants

    public enum IDFormat: String { case v4, v7, ulid }

    public static func identifier(_ format: IDFormat, now: Date = Date()) -> String {
        let bytes = randomBytes(16)
        switch format {
        case .v4: return UUID().uuidString.lowercased()
        case .v7:
            var value = timestamp(now) + bytes[6...]
            value[6] = 0x70 | (value[6] & 0x0F)
            value[8] = 0x80 | (value[8] & 0x3F)
            let hex = value.map { String(format: "%02x", $0) }.joined()
            var out = ""
            for (index, character) in hex.enumerated() {
                if [8, 12, 16, 20].contains(index) { out += "-" }
                out.append(character)
            }
            return out
        case .ulid:
            let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
            // 128 bits lus par paquets de 5, avec 2 bits nuls devant pour en faire 130.
            var out = "", buffer: UInt32 = 0, bits = 2
            for byte in timestamp(now) + bytes[6...] {
                buffer = (buffer << 8) | UInt32(byte)
                bits += 8
                while bits >= 5 {
                    bits -= 5
                    out.append(alphabet[Int((buffer >> UInt32(bits)) & 31)])
                }
            }
            return out
        }
    }

    private static func timestamp(_ date: Date) -> [UInt8] {
        let milliseconds = UInt64(date.timeIntervalSince1970 * 1000)
        return stride(from: 40, through: 0, by: -8).map { UInt8((milliseconds >> UInt64($0)) & 0xFF) }
    }

    public static func randomBytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8.random(in: 0...255) } }

    // MARK: Mots de passe

    public struct PasswordRules {
        public var length = 20
        public var uppercase = true, lowercase = true, digits = true, symbols = true, avoidAmbiguous = true
        public init() {}

        var groups: [[Character]] {
            let ambiguous: Set<Character> = Set("Il1O0o|`'\"")
            return [(uppercase, "ABCDEFGHIJKLMNOPQRSTUVWXYZ"), (lowercase, "abcdefghijklmnopqrstuvwxyz"),
                    (digits, "0123456789"), (symbols, "!@#$%^&*()-_=+[]{};:,.?/|`'\"")]
                .filter(\.0).map { $0.1.filter { !avoidAmbiguous || !ambiguous.contains($0) } }.map(Array.init)
        }
    }

    public static func password(_ rules: PasswordRules) throws -> String {
        let groups = rules.groups
        guard !groups.isEmpty else { throw ToolError("Active au moins un type de caractères.") }
        let alphabet = groups.flatMap { $0 }
        // On retire tout le mot de passe si un type manque. Forcer un caractère de chaque type biaiserait le tirage.
        while true {
            let candidate = (0..<max(rules.length, groups.count)).map { _ in alphabet.randomElement()! }
            if groups.allSatisfy({ group in candidate.contains(where: group.contains) }) { return String(candidate) }
        }
    }

    public static func passphrase(words: Int, separator: String, capitalize: Bool) -> String {
        (0..<words).map { _ in
            let word = WordList.french.randomElement()!
            return capitalize ? word.capitalized : word
        }.joined(separator: separator)
    }

    public static func entropyNote(bits: Double) -> String {
        let label = bits < 50 ? "faible" : bits < 75 ? "correct" : bits < 110 ? "fort" : "très fort"
        return "Environ \(Int(bits)) bits d'entropie : \(label)"
    }

    static func entropy(_ rules: PasswordRules) -> Double {
        Double(rules.length) * log2(Double(max(rules.groups.reduce(0) { $0 + $1.count }, 1)))
    }

    // MARK: Lorem ipsum

    private static let lorem = """
    lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna \
    aliqua enim ad minim veniam quis nostrud exercitation ullamco laboris nisi aliquip ex ea commodo consequat duis aute \
    irure in reprehenderit voluptate velit esse cillum eu fugiat nulla pariatur excepteur sint occaecat cupidatat non \
    proident sunt culpa qui officia deserunt mollit anim id est laborum
    """.split(separator: " ").map(String.init)

    public static func loremIpsum(unit: String, count: Int) -> String {
        func words(_ count: Int, opening: Bool) -> [String] {
            opening ? (Array(lorem.prefix(count)) + (0..<max(0, count - lorem.count)).map { _ in lorem.randomElement()! })
                : (0..<count).map { _ in lorem.randomElement()! }
        }
        func sentence(opening: Bool) -> String {
            var words = words(Int.random(in: 8...16), opening: opening)
            words[4] += ","
            let text = words.joined(separator: " ")
            return text.prefix(1).uppercased() + text.dropFirst() + "."
        }
        func sentences(_ count: Int, opening: Bool) -> String {
            (0..<count).map { sentence(opening: opening && $0 == 0) }.joined(separator: " ")
        }
        switch unit {
        case "words": return words(count, opening: true).joined(separator: " ")
        case "sentences": return sentences(count, opening: true)
        default: return (0..<count).map { sentences(Int.random(in: 4...7), opening: $0 == 0) }.joined(separator: "\n\n")
        }
    }

    // MARK: QR code

    public static func qrCode(_ text: String, correction: String) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = correction
        guard let code = filter.outputImage else {
            throw ToolError("Texte trop long pour un QR code : \(text.utf8.count) octets, la limite est de 2 953.")
        }
        // Marge blanche de 4 modules : la norme l'exige pour que les lecteurs trouvent le code.
        let framed = code.composited(over: CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -4, dy: -4)))
        let scaled = framed.transformed(by: CGAffineTransform(scaleX: 16, y: 16).translatedBy(x: 4, y: 4))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { throw ToolError("Le QR code n'a pas pu être dessiné.") }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ToolError("Le QR code n'a pas pu être enregistré.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

enum WordList {
    static let french: [String] = Array(Set("""
    abeille abricot acier agneau aigle ajonc album algue amande ambre ancre animal anneau arbre argile armure atelier \
    atlas aube aurore automne avion avocat azur bagage baleine balcon bambou banane banquise barque basilic bateau \
    berger beurre biscuit bison blason bleuet bocal boisson bonnet bosquet bouclier bougie boulanger boussole branche \
    brebis brique brise bronze brume buisson bureau cabane cactus cahier caillou calme camion canal canard cannelle \
    canyon carafe carotte carreau cascade casque castor cerise cerf chaise chalet chameau chandelle chapeau charbon \
    chardon chemin chene cheval chocolat cigale citron clairon clavier clocher cobalt cocotier colline colombe comete \
    compas concert copain coquille corail corbeau corde cosmos coton coude couleur courbe crayon crevette cristal \
    crocus cuivre cygne dauphin dentelle desert diamant domino dragon dune ecaille echelle eclair ecluse ecorce \
    ecureuil elan emeraude encrier epice epingle erable escargot etable etang etoile fable facade faisan falaise \
    faucon fenouil ferme fermier feuille figue filet flamme fleuve flocon flute fontaine forge fougere fourmi fraise \
    framboise fregate fromage fusain galaxie galet garage gazelle genou geyser gibier girafe givre glacier globe \
    gondole gorille goudron grange granit grenier grillon grotte guepard guitare hameau hamster haricot harpe hermine \
    herisson hibou hiver homard horizon horloge huile iguane iris ivoire jaguar jardin jasmin jonquille journal jumelle \
    jungle kayak kiwi koala lagune laiton lama lanterne lavande legume lentille levain lezard lichen lierre lilas \
    limace limonade linge lionne livre loutre lucarne lumiere lune lutin lynx machine magnolia maison mangue manteau \
    marbre marin marmotte marron martinet masque matelot melodie melon menthe mercure merle meteore miel mimosa minute \
    miroir moineau montagne montre mosaique mouette moulin mousse muguet murier musique myrtille nacre narval navire \
    nectar neige nenuphar noisette nomade nuage oasis ocean olive ombre opale orage orange orchidee orge origan orme \
    ortie osier otarie ourson outil paille palmier panda panier papaye papier papillon parfum passerelle pastel patate \
    pavot peche peinture pelican perle persil phare phoque piano pierre pigeon pinceau pingouin pinson pirate pivoine \
    planete plaine platane plume poire poivre poney porte potier poulain prairie prisme prune puma puzzle pyramide \
    quartz quille radeau radis raisin rameau raquette reglisse renard requin riviere rizière robot rocher romarin ronce \
    roseau rosee rouge route ruban rubis ruche ruisseau sable safran salade sapin sardine saturne saule saumon savane \
    savon sentier serpent sillon sirop soleil sorbet souris spirale statue sureau tabouret talisman tambour tapis \
    tarte taureau temple terrasse theatre thym tigre tilleul tisane toiture tomate tonneau topaze torrent tortue toucan \
    tournesol tracteur trefle tresor triton trompette truffe tulipe tunnel turbine turquoise vague vallee vanille \
    vautour velours verger verger verre vignoble village violette violon voilier volcan voyage wagon yaourt zebre zenith
    """.folding(options: .diacriticInsensitive, locale: nil).split(separator: " ").map(String.init))).sorted()
}
