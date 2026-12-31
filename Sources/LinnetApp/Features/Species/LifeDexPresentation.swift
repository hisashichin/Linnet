import LinnetCore
import SwiftUI

enum SpeciesNamePreference: String, CaseIterable, Identifiable {
    case automatic, chinese, japanese, english
    static let key = "workspace.speciesNameLanguage"
    var id: String { rawValue }
    var title: String { switch self { case .automatic: L("跟随界面语言"); case .chinese: "中文"; case .japanese: "日本語"; case .english: "English" } }
    func language(interfaceLanguages: [String] = [InterfaceLanguage.current.rawValue]) -> NameLanguage {
        switch self {
        case .chinese: return .chinese
        case .japanese: return .japanese
        case .english: return .english
        case .automatic:
            let language = (interfaceLanguages.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
            return language.hasPrefix("zh") ? .chinese : language.hasPrefix("ja") ? .japanese : .english
        }
    }
}

/// A second name beside the first, smaller and quieter, as Merlin offers; off unless chosen.
enum SpeciesSecondNamePreference: String, CaseIterable, Identifiable {
    case off, chinese, japanese, english
    static let key = "workspace.speciesSecondNameLanguage"
    /// Whether the italic scientific name is shown under a species' name.
    static let scientificKey = "workspace.speciesShowScientific"
    var id: String { rawValue }
    var title: String { switch self { case .off: L("不显示"); case .chinese: "中文"; case .japanese: "日本語"; case .english: "English" } }
    var language: NameLanguage? { switch self { case .off: nil; case .chinese: .chinese; case .japanese: .japanese; case .english: .english } }
    /// The species' name in the chosen language, unless it is the name already shown first (or there is none).
    func name(_ fields: TaxonFields, primary: String, fallback: (NameLanguage) -> String? = { _ in nil }) -> String? {
        guard let language else { return nil }
        let own: String? = switch language { case .chinese: fields.chineseName; case .japanese: fields.japaneseName; case .english: fields.englishName }
        guard let value = (own?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap({ $0.isEmpty ? nil : $0 }) ?? fallback(language),
              value != primary, value != fields.scientificName else { return nil }
        return value
    }
}

struct SpeciesNamePresentation {
    let primary: String
    let alternatives: [String]
    let scientific: String
    var primaryIsScientific: Bool { primary == scientific }
    /// `fallback` is a name in the preferred language from elsewhere (eBird), used when the library has none of its own.
    init(_ fields: TaxonFields, preference: SpeciesNamePreference, fallback: String? = nil, interfaceLanguages: [String] = [InterfaceLanguage.current.rawValue]) {
        scientific = fields.scientificName
        func cleaned(_ value: String?) -> String? {
            guard let result = value?.trimmingCharacters(in: .whitespacesAndNewlines), !result.isEmpty else { return nil }; return result
        }
        let localized: String?
        switch preference.language(interfaceLanguages: interfaceLanguages) {
        case .chinese: localized = fields.chineseName
        case .japanese: localized = fields.japaneseName
        case .english: localized = fields.englishName
        }
        primary = cleaned(localized) ?? cleaned(fallback) ?? cleaned(fields.englishName) ?? scientific
        var seen = Set([primary.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX")), scientific.lowercased()])
        alternatives = [fields.chineseName, fields.japaneseName, fields.englishName].compactMap(cleaned).filter {
            seen.insert($0.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))).inserted
        }
    }
}

struct LifeDexGroupStyle {
    let group: ObservationGroup?
    var title: String { group?.title ?? L("尚未分组") }
}

struct LifeDexCardIdentity: View {
    let record: LifeDexCardRecord
    static func label(entries: [PersonalLifeDexEntry]) -> String {
        entries.sorted(by: LifeDexMemberOrder.precedes)
            .map { $0.owner.photographerCode + " " + ($0.counts ? $0.formattedNumber : L("未编号")) }.joined(separator: " · ")
    }
    var body: some View {
        Text(Self.label(entries: record.entries))
            .font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(Color.secondary)
            .lineLimit(1).minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
    }
}

/// The bird orders' names; eBird's list gives orders only in Latin. Unknown orders keep their Latin name. The Chinese is
/// also the key the other languages are found by.
enum LifeDexOrderNames {
    static let chinese: [String: String] = [
        "Struthioniformes": "鸵鸟目", "Rheiformes": "美洲鸵目", "Tinamiformes": "䳍形目", "Casuariiformes": "鹤鸵目", "Apterygiformes": "无翼鸟目",
        "Anseriformes": "雁形目", "Galliformes": "鸡形目", "Phoenicopteriformes": "红鹳目", "Podicipediformes": "䴙䴘目", "Columbiformes": "鸽形目",
        "Mesitornithiformes": "拟鹑目", "Pterocliformes": "沙鸡目", "Otidiformes": "鸨形目", "Musophagiformes": "蕉鹃目", "Cuculiformes": "鹃形目",
        "Caprimulgiformes": "夜鹰目", "Steatornithiformes": "油鸱目", "Nyctibiiformes": "林鸱目", "Podargiformes": "蟆口鸱目", "Aegotheliformes": "裸鼻鸱目",
        "Apodiformes": "雨燕目", "Opisthocomiformes": "麝雉目", "Gruiformes": "鹤形目", "Charadriiformes": "鸻形目", "Eurypygiformes": "日鳽目",
        "Phaethontiformes": "鹲形目", "Gaviiformes": "潜鸟目", "Sphenisciformes": "企鹅目", "Procellariiformes": "鹱形目", "Ciconiiformes": "鹳形目",
        "Suliformes": "鲣鸟目", "Pelecaniformes": "鹈形目", "Cathartiformes": "美洲鹫目", "Accipitriformes": "鹰形目", "Strigiformes": "鸮形目",
        "Coliiformes": "鼠鸟目", "Leptosomiformes": "鹃三宝鸟目", "Trogoniformes": "咬鹃目", "Bucerotiformes": "犀鸟目", "Coraciiformes": "佛法僧目",
        "Galbuliformes": "鹟䴕目", "Piciformes": "啄木鸟目", "Cariamiformes": "叫鹤目", "Falconiformes": "隼形目", "Psittaciformes": "鹦鹉目",
        "Passeriformes": "雀形目",
    ]
}

/// Chinese names of bird families. eBird's list names families only in English, even in its Chinese edition;
/// families missing here keep their Latin name.
enum LifeDexFamilyNames {
    static let chinese: [String: String] = [
        "Struthionidae": "鸵鸟科", "Rheidae": "美洲鸵科", "Tinamidae": "䳍科", "Casuariidae": "鹤鸵科", "Apterygidae": "几维科",
        "Anatidae": "鸭科", "Anhimidae": "叫鸭科", "Megapodiidae": "冢雉科", "Cracidae": "凤冠雉科", "Numididae": "珠鸡科",
        "Odontophoridae": "齿鹑科", "Phasianidae": "雉科", "Phoenicopteridae": "红鹳科", "Podicipedidae": "䴙䴘科", "Columbidae": "鸠鸽科",
        "Mesitornithidae": "拟鹑科", "Pteroclidae": "沙鸡科", "Otididae": "鸨科", "Musophagidae": "蕉鹃科", "Cuculidae": "杜鹃科",
        "Podargidae": "蛙口夜鹰科", "Caprimulgidae": "夜鹰科", "Steatornithidae": "油鸱科", "Nyctibiidae": "林鸱科", "Aegothelidae": "裸鼻鸱科",
        "Apodidae": "雨燕科", "Hemiprocnidae": "凤头雨燕科", "Trochilidae": "蜂鸟科", "Opisthocomidae": "麝雉科", "Sarothruridae": "侏秧鸡科",
        "Heliornithidae": "鳍趾䴘科", "Rallidae": "秧鸡科", "Psophiidae": "喇叭声鹤科", "Aramidae": "秧鹤科", "Gruidae": "鹤科",
        "Turnicidae": "三趾鹑科", "Burhinidae": "石鸻科", "Chionidae": "鞘嘴鸥科", "Haematopodidae": "蛎鹬科", "Ibidorhynchidae": "鹮嘴鹬科",
        "Recurvirostridae": "反嘴鹬科", "Charadriidae": "鸻科", "Pluvianidae": "埃及燕鸻科", "Rostratulidae": "彩鹬科", "Jacanidae": "水雉科",
        "Pedionomidae": "领鹑科", "Thinocoridae": "籽鹬科", "Scolopacidae": "鹬科", "Dromadidae": "蟹鸻科", "Glareolidae": "燕鸻科",
        "Laridae": "鸥科", "Stercorariidae": "贼鸥科", "Alcidae": "海雀科", "Rhynochetidae": "鹭鹤科", "Eurypygidae": "日鳽科",
        "Phaethontidae": "鹲科", "Gaviidae": "潜鸟科", "Spheniscidae": "企鹅科", "Diomedeidae": "信天翁科", "Oceanitidae": "洋海燕科",
        "Hydrobatidae": "海燕科", "Procellariidae": "鹱科", "Ciconiidae": "鹳科", "Fregatidae": "军舰鸟科", "Sulidae": "鲣鸟科",
        "Anhingidae": "蛇鹈科", "Phalacrocoracidae": "鸬鹚科", "Pelecanidae": "鹈鹕科", "Scopidae": "锤头鹳科", "Balaenicipitidae": "鲸头鹳科",
        "Ardeidae": "鹭科", "Threskiornithidae": "鹮科", "Cathartidae": "美洲鹫科", "Sagittariidae": "蛇鹫科", "Pandionidae": "鹗科",
        "Accipitridae": "鹰科", "Tytonidae": "草鸮科", "Strigidae": "鸱鸮科", "Coliidae": "鼠鸟科", "Leptosomidae": "鹃三宝鸟科",
        "Trogonidae": "咬鹃科", "Upupidae": "戴胜科", "Phoeniculidae": "林戴胜科", "Bucorvidae": "地犀鸟科", "Bucerotidae": "犀鸟科",
        "Todidae": "短尾鴗科", "Momotidae": "翠鴗科", "Alcedinidae": "翠鸟科", "Meropidae": "蜂虎科", "Coraciidae": "佛法僧科",
        "Brachypteraciidae": "地三宝鸟科", "Galbulidae": "鹟䴕科", "Bucconidae": "蓬头䴕科", "Capitonidae": "须䴕科", "Ramphastidae": "巨嘴鸟科",
        "Megalaimidae": "拟啄木鸟科", "Lybiidae": "非洲拟䴕科", "Indicatoridae": "响蜜䴕科", "Picidae": "啄木鸟科", "Cariamidae": "叫鹤科",
        "Falconidae": "隼科", "Strigopidae": "鸮鹦鹉科", "Cacatuidae": "凤头鹦鹉科", "Psittacidae": "鹦哥科", "Psittaculidae": "鹦鹉科",
        "Acanthisittidae": "刺鹩科", "Pittidae": "八色鸫科", "Eurylaimidae": "阔嘴鸟科", "Calyptomenidae": "绿阔嘴鸟科", "Furnariidae": "灶鸟科",
        "Thamnophilidae": "蚁鵙科", "Tyrannidae": "霸鹟科", "Cotingidae": "伞鸟科", "Pipridae": "娇鹟科", "Menuridae": "琴鸟科",
        "Ptilonorhynchidae": "园丁鸟科", "Maluridae": "细尾鹩莺科", "Meliphagidae": "吸蜜鸟科", "Pardalotidae": "斑啄果鸟科", "Acanthizidae": "刺嘴莺科",
        "Pomatostomidae": "弯嘴鹛科", "Campephagidae": "山椒鸟科", "Pachycephalidae": "啸鹟科", "Vireonidae": "莺雀科", "Oriolidae": "黄鹂科",
        "Vangidae": "钩嘴鵙科", "Artamidae": "燕鵙科", "Aegithinidae": "雀鹎科", "Rhipiduridae": "扇尾鹟科", "Dicruridae": "卷尾科",
        "Monarchidae": "王鹟科", "Paradisaeidae": "极乐鸟科", "Laniidae": "伯劳科", "Corvidae": "鸦科", "Petroicidae": "鸲鹟科",
        "Picathartidae": "岩鹛科", "Bombycillidae": "太平鸟科", "Ptiliogonatidae": "丝鹟科", "Dulidae": "棕榈䳭科", "Stenostiridae": "仙莺科",
        "Paridae": "山雀科", "Remizidae": "攀雀科", "Panuridae": "文须雀科", "Alaudidae": "百灵科", "Cisticolidae": "扇尾莺科",
        "Acrocephalidae": "苇莺科", "Locustellidae": "蝗莺科", "Pnoepygidae": "鳞胸鹪鹛科", "Hirundinidae": "燕科", "Pycnonotidae": "鹎科",
        "Phylloscopidae": "柳莺科", "Cettiidae": "树莺科", "Aegithalidae": "长尾山雀科", "Sylviidae": "莺鹛科", "Paradoxornithidae": "鸦雀科",
        "Zosteropidae": "绣眼鸟科", "Timaliidae": "林鹛科", "Pellorneidae": "幽鹛科", "Alcippeidae": "雀鹛科", "Leiothrichidae": "噪鹛科",
        "Regulidae": "戴菊科", "Sittidae": "䴓科", "Tichodromidae": "旋壁雀科", "Certhiidae": "旋木雀科", "Troglodytidae": "鹪鹩科",
        "Polioptilidae": "蚋莺科", "Elachuridae": "丽星鹩鹛科", "Cinclidae": "河乌科", "Sturnidae": "椋鸟科", "Mimidae": "嘲鸫科",
        "Turdidae": "鸫科", "Muscicapidae": "鹟科", "Chloropseidae": "叶鹎科", "Irenidae": "和平鸟科", "Dicaeidae": "啄花鸟科",
        "Nectariniidae": "花蜜鸟科", "Passeridae": "雀科", "Ploceidae": "织雀科", "Estrildidae": "梅花雀科", "Viduidae": "寡妇鸟科",
        "Prunellidae": "岩鹨科", "Urocynchramidae": "朱鹀科", "Motacillidae": "鹡鸰科", "Fringillidae": "燕雀科", "Calcariidae": "铁爪鹀科",
        "Emberizidae": "鹀科", "Passerellidae": "雀鹀科", "Icteridae": "拟鹂科", "Parulidae": "森莺科", "Cardinalidae": "美洲雀科",
        "Thraupidae": "裸鼻雀科",
    ]
}
