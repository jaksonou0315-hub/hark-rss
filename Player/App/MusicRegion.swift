import SwiftUI

// MARK: - 1.23.62 音乐地区分类（用户 2026-12-07 要求）
// 音乐主页一排可横滑的地区：华语（可再分国语 / 粤语）、K-Pop、J-Pop、T-Pop、V-Pop、欧美、拉丁、东南亚、动漫歌曲、其他（1.23.341：印度改东南亚，泰/越仍单列）；空的不显示。
// 按歌手归类（同一歌手含合并的别名一致），专辑 / 歌曲自己的流派标签可以覆盖。
// 判定顺序（1.23.341 严格化，用户：华语里混了国外歌手）：
//   手动 > 内置歌手国籍表（含外国歌手的中文译名，如李知恩/霉霉）> MusicBrainz 国家 > 韩/日语言标记
//   > Apple Music 强流派 > 文件强流派（过半）> 严格文字判定 > 文件夹路径 > 其他。
//   严格点：汉字只认歌手名（歌名/专辑名的中文译名不把外国歌手判成华语）；「中文/chinese」是弱流派词，
//   拉丁名歌手不靠它进华语；华语文件夹盖不过拉丁/谚文/假名歌手名；判定不了归「其他」，不乱塞。
//   语言标记只认 ko/ja（zh/en 只是名字写法，外国歌手的中文译名也标 zh，不能当国籍）。
// 全部在后台算，结果存本机，启动时先用上次的结果。

enum MusicRegion: String, CaseIterable, Codable, Hashable {
    case cpop, kpop, jpop, tpop, vpop, west, latin, sea, anime, other
    var title: String {
        switch self {
        case .cpop: "华语"; case .kpop: "K-Pop"; case .jpop: "J-Pop"; case .tpop: "T-Pop"; case .vpop: "V-Pop"
        case .west: "欧美"; case .latin: "拉丁"; case .sea: "东南亚"; case .anime: "动漫歌曲"; case .other: "其他"
        }
    }
    var subtitle: String {
        switch self {
        case .cpop: "C-Pop"; case .kpop: "韩语"; case .jpop: "日语"; case .tpop: "泰语"; case .vpop: "越南语"
        case .west: "Western"; case .latin: "Latin"; case .sea: "Southeast Asia"; case .anime: "Anime"; case .other: "Other"
        }
    }
    var colors: [Color] {
        switch self {
        case .cpop: [Color(red: 0.86, green: 0.18, blue: 0.22), Color(red: 0.98, green: 0.55, blue: 0.20)]
        case .kpop: [Color(red: 0.93, green: 0.30, blue: 0.62), Color(red: 0.55, green: 0.33, blue: 0.95)]
        case .jpop: [Color(red: 0.98, green: 0.45, blue: 0.55), Color(red: 0.99, green: 0.75, blue: 0.80)]
        case .tpop: [Color(red: 0.15, green: 0.42, blue: 0.85), Color(red: 0.85, green: 0.22, blue: 0.30)]
        case .vpop: [Color(red: 0.90, green: 0.20, blue: 0.15), Color(red: 0.98, green: 0.80, blue: 0.15)]
        case .west: [Color(red: 0.20, green: 0.35, blue: 0.80), Color(red: 0.25, green: 0.70, blue: 0.90)]
        case .latin: [Color(red: 0.95, green: 0.50, blue: 0.10), Color(red: 0.20, green: 0.70, blue: 0.40)]
        case .sea: [Color(red: 0.98, green: 0.55, blue: 0.15), Color(red: 0.10, green: 0.55, blue: 0.30)]
        case .anime: [Color(red: 0.40, green: 0.30, blue: 0.95), Color(red: 0.25, green: 0.80, blue: 0.85)]
        case .other: [Color(white: 0.45), Color(white: 0.65)]
        }
    }
}

/// 华语再分：国语 / 粤语
enum MusicCSub: String, CaseIterable, Codable, Hashable {
    case mandarin, cantonese
    var title: String { self == .mandarin ? "国语" : "粤语" }
}

/// 一首歌的分类结果；存成 "cpop" / "cpop.cantonese" 这种短字符串
struct RegionTag: Hashable {
    var region: MusicRegion
    var sub: MusicCSub? = nil
    var code: String { sub.map { region.rawValue + "." + $0.rawValue } ?? region.rawValue }
    init(_ r: MusicRegion, _ s: MusicCSub? = nil) { region = r; sub = r == .cpop ? s : nil }
    init?(code: String) {
        let p = code.split(separator: ".").map(String.init)
        if p.first == "india" { self.init(.other); return }   // 1.23.341 印度分类取消，旧代码归其他
        guard let r = p.first.flatMap(MusicRegion.init(rawValue:)) else { return nil }
        self.init(r, p.count > 1 ? MusicCSub(rawValue: p[1]) : nil)
    }
    var title: String { sub.map { region.title + " · " + $0.title } ?? region.title }
}

// MARK: - 判定规则（纯函数，后台线程可用）

enum RegionGuess {
    /// 流派关键词（小写 contains）：强词能定地区，弱词（中文/chinese/广东等）只在歌手名有汉字时才算华语。
    /// 先具体后笼统；强词全表先扫一遍，再扫弱词。
    private static let genreRules: [(RegionTag, [String], [String])] = [
        (RegionTag(.anime), ["anime", "anison", "アニメ", "动漫", "動漫", "动画", "動畫", "acg", "vocaloid", "ボカロ", "game music", "游戏音乐"], []),
        (RegionTag(.kpop), ["k-pop", "kpop", "k pop", "korean", "k-indie", "k-rock", "k-ballad", "k-hip", "韩语", "韓語", "韩国", "韓國", "韩流", "가요"], []),
        (RegionTag(.jpop), ["j-pop", "jpop", "j pop", "j-rock", "jrock", "japanese", "city pop", "enka", "演歌", "日语", "日語", "日本", "邦楽"], []),
        (RegionTag(.cpop, .cantonese), ["cantopop", "cantonese", "canto-pop", "粤语", "粵語", "港乐", "港樂"], ["广东", "廣東"]),
        (RegionTag(.cpop, .mandarin), ["mandopop", "mandarin", "国语", "國語", "普通话", "普通話"], []),
        (RegionTag(.cpop), ["c-pop", "cpop", "华语", "華語", "台语", "台語", "闽南", "閩南", "hokkien", "国风", "國風", "中国风", "中國風"], ["chinese", "中文", "taiwanese"]),
        (RegionTag(.tpop), ["t-pop", "tpop", "thai", "泰语", "泰語", "泰国", "泰國", "luk thung", "ลูกทุ่ง"], []),
        (RegionTag(.vpop), ["v-pop", "vpop", "vietnam", "越南", "nhạc"], []),
        (RegionTag(.sea), ["malay", "indonesian", "filipino", "tagalog", "opm", "burmese", "myanmar", "khmer", "cambodian", "dangdut",
                           "malaysia", "indonesia", "philippines", "singapore", "东南亚", "東南亞", "马来", "馬來", "印尼", "菲律宾", "菲律賓",
                           "缅甸", "緬甸", "柬埔寨", "老挝", "老撾", "新加坡"], []),
        (RegionTag(.latin), ["latin", "reggaeton", "reggaetón", "salsa", "bachata", "cumbia", "bossa", "merengue", "tango", "flamenco", "拉丁", "música"], []),
    ]
    /// 文件夹名里另外认的词（只在路径里用）；华语文件夹是弱信号，盖不过歌手名本身
    private static let pathExtra: [(RegionTag, [String], [String])] = [
        (RegionTag(.west), ["欧美", "歐美", "英文歌", "western", "billboard"], ["英文"]),
        (RegionTag(.cpop), [], ["华语", "華語", "中文歌", "内地", "內地", "台湾", "台灣", "流行华语", "香港", "广东", "廣東"]),
        (RegionTag(.kpop), ["韩语", "韓語", "韩国", "韓國", "韩文"], []),
        (RegionTag(.jpop), ["日语", "日語", "日本", "日文"], []),
        (RegionTag(.tpop), ["泰语", "泰語", "泰国", "泰國"], []),
        (RegionTag(.vpop), ["越南"], []),
        (RegionTag(.sea), ["东南亚", "東南亞", "马来", "馬來", "印尼", "菲律宾", "菲律賓", "缅甸", "緬甸", "柬埔寨", "老挝", "老撾"], []),
        (RegionTag(.latin), ["拉丁"], []),
    ]

    static func fromGenre(_ s: String?) -> (tag: RegionTag, strong: Bool)? {
        guard let s = s?.trimmed.lowercased(), !s.isEmpty else { return nil }
        for (t, ks, _) in genreRules where ks.contains(where: { s.contains($0) }) { return (t, true) }
        for (t, _, ks) in genreRules where ks.contains(where: { s.contains($0) }) { return (t, false) }
        return nil
    }
    static func fromPath(_ s: String) -> (tag: RegionTag, strong: Bool)? {
        let l = s.lowercased()
        // 只看文件夹部分，按词边界粗略过滤：拉丁关键词要两边不是字母
        for (t, ks, _) in genreRules + pathExtra {
            for k in ks where contains(l, k) { return (t, true) }
        }
        for (t, _, ks) in genreRules + pathExtra {
            for k in ks where contains(l, k) { return (t, false) }
        }
        return nil
    }
    private static func contains(_ s: String, _ k: String) -> Bool {
        guard k.unicodeScalars.allSatisfy({ $0.isASCII }) else { return s.contains(k) }
        var from = s.startIndex
        while let r = s.range(of: k, range: from..<s.endIndex) {
            let before = r.lowerBound == s.startIndex ? nil : s[s.index(before: r.lowerBound)]
            let after = r.upperBound == s.endIndex ? nil : s[r.upperBound]
            if !(before?.isLetter ?? false) && !(after?.isLetter ?? false) { return true }
            from = r.upperBound
        }
        return false
    }

    enum Script { case hangul, kana, thai, viet, sea, indic, han, latin }
    /// 一段文字里出现了哪些文字（sea = 缅文/高棉文/老挝文）
    static func scripts(_ s: String) -> Set<Script> {
        var out = Set<Script>()
        for u in s.unicodeScalars {
            let v = u.value
            switch v {
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: out.insert(.hangul)
            case 0x3040...0x30FF, 0x31F0...0x31FF: out.insert(.kana)
            case 0x0E00...0x0E7F: out.insert(.thai)
            case 0x1000...0x109F, 0x1780...0x17FF, 0x0E80...0x0EFF: out.insert(.sea)
            case 0x0900...0x0DFF: out.insert(.indic)
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: out.insert(.han)
            case 0x1EA0...0x1EF9, 0x01A0, 0x01A1, 0x01AF, 0x01B0, 0x0110, 0x0111: out.insert(.viet)   // ạ ả ấ … ơ ư đ
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: out.insert(.latin)
            default: break
            }
        }
        return out
    }

    // MARK: 歌手身份（国籍/语言）——比流派标签、文件夹、歌名文字都可信

    /// 比较用规整：繁→简、小写、去重音、只留字母数字（与 ArtistAlias.norm 同口径，本文件自带一份保纯函数）
    static func normName(_ s: String) -> String {
        let hans = s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s
        return hans.lowercased().folding(options: [.widthInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// 内置常见歌手国籍表：含外国歌手的中文译名/粉丝昵称（汉字名不再误判华语），
    /// 也含英文艺名的华语歌手与新加坡/马来华语歌手（不被东南亚国家抢走）。
    private static let knownLists: [(RegionTag, [String])] = [
        (RegionTag(.kpop), ["IU", "아이유", "李知恩", "BLACKPINK", "BTS", "방탄소년단", "防弹少年团", "TWICE", "EXO", "BIGBANG", "Girls' Generation",
                            "소녀시대", "少女时代", "Super Junior", "TVXQ", "동방신기", "东方神起", "SHINee", "Red Velvet", "aespa", "IVE",
                            "NewJeans", "LE SSERAFIM", "Stray Kids", "SEVENTEEN", "NCT", "TXT", "ENHYPEN", "ITZY", "(G)I-DLE", "여자아이들",
                            "PSY", "G-Dragon", "권지용", "权志龙", "Taeyeon", "김태연", "金泰妍", "Baekhyun", "변백현", "边伯贤", "Jay Park", "박재범", "朴宰范",
                            "Zion.T", "Crush", "Heize", "Chungha", "김청하", "金请夏", "Sunmi", "선미", "宣美", "Hyuna", "현아", "泫雅", "Rain", "정지훈", "郑智薰",
                            "BoA", "보아", "宝儿", "Lee Hyori", "이효리", "李孝利", "Kim Jong Kook", "김종국", "金钟国", "Davichi", "SG Wannabe",
                            "Brown Eyed Soul", "Urban Zakapa", "Bolbbalgan4", "볼빨간사춘기", "脸红的思春期", "AKMU", "악뮤", "乐童音乐家", "Epik High",
                            "Dynamic Duo", "Beenzino", "Changmo", "BIBI", "Lee Hi", "이하이", "李遐怡", "Rosé", "Jennie", "Lisa", "Jisoo",
                            "Jungkook", "전정국", "田柾国", "Jimin", "박지민", "朴智旻", "Kim Taehyung", "김태형", "金泰亨", "Suga", "J-Hope",
                            "BamBam", "Nichkhun", "尼坤", "Taeyang", "태양", "太阳", "Daesung", "대성", "姜大声", "Seungri", "승리", "李胜利",
                            "Wanna One", "I.O.I", "MAMAMOO", "Apink", "GFRIEND", "여자친구", "小女友", "Lovelyz", "OH MY GIRL", "fromis_9",
                            "THE BOYZ", "ATEEZ", "TREASURE", "GOT7", "MONSTA X", "PENTAGON", "BTOB", "WINNER", "iKON", "2NE1", "Wonder Girls",
                            "f(x)", "Miss A", "Sistar", "씨스타", "T-ara", "티아라", "皇冠团", "KARA", "카라", "After School", "AOA", "EXID",
                            "Girl's Day", "Hyolyn", "효린", "孝琳", "Ailee", "에일리", "李艺真", "Gummy", "거미", "K.Will", "케이윌", "Baek Ji Young", "백지영", "白智英",
                            "Lee Seung Gi", "이승기", "李昇基", "Sung Si Kyung", "성시경", "成始璄", "Park Hyo Shin", "박효신", "朴孝信", "Naul", "나얼",
                            "10cm", "Standing Egg", "Melomance", "멜로망스", "Paul Kim", "폴킴", "Jung Seung Hwan", "정승환", "郑承焕", "Roy Kim", "로이킴",
                            "Sam Kim", "샘김", "Eric Nam", "에릭남", "Henry Lau", "헨리", "刘宪华", "Amber Liu", "刘逸云", "Zhou Mi", "周觅"]),
        (RegionTag(.jpop), ["Utada Hikaru", "宇多田光", "宇多田ヒカル", "Ayumi Hamasaki", "滨崎步", "浜崎あゆみ", "Namie Amuro", "安室奈美惠", "安室奈美恵",
                            "Arashi", "岚", "嵐", "AKB48", "Nogizaka46", "乃木坂46", "Keyakizaka46", "欅坂46", "Official HIGE DANdism", "YOASOBI",
                            "Kenshi Yonezu", "米津玄师", "米津玄師", "Aimyon", "爱缪", "あいみょん", "Fujii Kaze", "藤井风", "藤井風", "Vaundy", "Ado",
                            "Aimer", "milet", "back number", "King Gnu", "RADWIMPS", "ONE OK ROCK", "Mr.Children", "Southern All Stars", "南方之星",
                            "サザンオールスターズ", "B'z", "X Japan", "L'Arc~en~Ciel", "GLAY", "Luna Sea", "Perfume", "BABYMETAL",
                            "Eir Aoi", "蓝井艾露", "藍井エイル", "Yui", "yui", "miwa", "Superfly", "Ikimonogakari", "生物股长", "いきものがかり",
                            "Dreams Come True", "美梦成真", "Hikaru Utada", "Misaki Iwasa", "岩佐美咲", "May J.", "Crystal Kay", "BENI",
                            "Koda Kumi", "倖田来未", "倖田來未", "Ai Otsuka", "大冢爱", "大塚愛", "Yuna Ito", "伊藤由奈", "Mika Nakashima", "中岛美嘉", "中島美嘉",
                            "Ringo Shiina", "椎名林檎", "Tokyo Jihen", "东京事变", "東京事変", "Gen Hoshino", "星野源", "Masaki Suda", "菅田将晖", "菅田将暉",
                            "Daichi Miura", "三浦大知", "Kana Nishino", "西野加奈", "西野カナ", "JUJU", "MISIA", "Ken Hirai", "平井坚", "平井堅",
                            "Kazumasa Oda", "小田和正", "Tatsuro Yamashita", "山下达郎", "山下達郎", "Mariya Takeuchi", "竹内玛莉亚", "竹内まりや",
                            "Anri", "杏里", "Miki Matsubara", "松原美希", "松原みき", "Yumi Matsutoya", "松任谷由实", "松任谷由実", "Seiko Matsuda", "松田圣子", "松田聖子",
                            "Akina Nakamori", "中森明菜", "Momoe Yamaguchi", "山口百惠", "山口百恵", "Hibari Misora", "美空云雀", "美空ひばり",
                            "Joe Hisaishi", "久石让", "久石譲", "Ryuichi Sakamoto", "坂本龙一", "坂本龍一", "Yoko Kanno", "菅野洋子", "菅野よう子",
                            "Hiroyuki Sawano", "泽野弘之", "澤野弘之", "TK from Ling tosite sigure", "ReoNa", "ずっと真夜中でいいのに。",
                            "ZUTOMAYO", "Fujifabric", "SEKAI NO OWARI", "世界末日", "Mrs. GREEN APPLE", "Official髭男dism", "Hiroaki Tsutsumi"]),
        (RegionTag(.west), ["Taylor Swift", "泰勒斯威夫特", "霉霉", "Justin Bieber", "贾斯汀比伯", "Ed Sheeran", "艾德希兰", "黄老板", "Adele", "阿黛尔",
                            "Bruno Mars", "布鲁诺马尔斯", "火星哥", "Beyoncé", "碧昂丝", "Rihanna", "蕾哈娜", "Lady Gaga", "嘎嘎小姐", "Katy Perry", "凯蒂佩里", "水果姐",
                            "Ariana Grande", "A妹", "Billie Eilish", "碧梨", "Dua Lipa", "啪姐", "Eminem", "阿姆", "Michael Jackson", "迈克尔杰克逊",
                            "Madonna", "麦当娜", "Celine Dion", "席琳迪翁", "Mariah Carey", "玛丽亚凯莉", "牛姐", "Whitney Houston", "惠特尼休斯顿",
                            "Coldplay", "酷玩乐队", "Maroon 5", "魔力红", "Imagine Dragons", "梦龙乐队", "OneRepublic", "共和时代", "Linkin Park", "林肯公园",
                            "Backstreet Boys", "后街男孩", "Westlife", "西城男孩", "Britney Spears", "布兰妮", "Christina Aguilera", "克里斯蒂娜阿奎莱拉",
                            "Justin Timberlake", "贾老板", "Shawn Mendes", "萌德", "Charlie Puth", "断眉", "Sam Smith", "骚姆", "Harry Styles", "哈卷",
                            "Zayn Malik", "Selena Gomez", "赛琳娜戈麦斯", "Miley Cyrus", "麦莉赛勒斯", "Nicki Minaj", "麻辣鸡", "Drake", "Kanye West", "侃爷",
                            "Jay-Z", "Usher", "Chris Brown", "Ne-Yo", "Akon", "Pitbull", "Flo Rida", "Jason Mraz", "John Legend", "Alicia Keys",
                            "P!nk", "Avril Lavigne", "艾薇儿", "Kelly Clarkson", "Leona Lewis", "James Blunt", "詹姆斯布朗特", "One Direction", "单向乐队",
                            "The Weeknd", "盆栽哥", "Post Malone", "马龙", "Kendrick Lamar", "Travis Scott", "Cardi B", "Doja Cat", "Olivia Rodrigo",
                            "Lana Del Rey", "打雷姐", "Lorde", "Halsey", "Camila Cabello", "卡妹", "Shawn Mendes", "Bebe Rexha", "Anne-Marie",
                            "Ellie Goulding", "Rita Ora", "Jessie J", "结石姐", "Demi Lovato", "Tove Lo", "Zara Larsson", "Alan Walker", "Marshmello", "棉花糖",
                            "The Chainsmokers", "烟鬼组合", "Calvin Harris", "高跟鞋", "David Guetta", "Avicii", "A神", "Martin Garrix", "小马丁",
                            "Kygo", "Zedd", "Diplo", "Skrillex", "Deadmau5", "Daft Punk", "蠢朋克", "Gorillaz", "街头霸王", "Arctic Monkeys", "北极猴子",
                            "The 1975", "1975乐队", "The Killers", "杀手乐队", "Muse", "缪斯乐队", "Radiohead", "电台司令", "Oasis", "绿洲乐队",
                            "Blur", "糊涂乐队", "U2", "Queen", "皇后乐队", "The Beatles", "披头士", "甲壳虫乐队", "ABBA", "阿巴乐队",
                            "Bon Jovi", "邦乔维", "Guns N' Roses", "枪炮玫瑰", "Metallica", "金属乐队", "AC/DC", "Nirvana", "涅槃乐队",
                            "Eagles", "老鹰乐队", "Fleetwood Mac", "Led Zeppelin", "齐柏林飞艇", "Pink Floyd", "平克弗洛伊德", "Bob Dylan", "鲍勃迪伦",
                            "Elton John", "艾尔顿约翰", "David Bowie", "大卫鲍伊", "Prince", "王子", "George Michael", "乔治迈克尔",
                            "Sting", "Phil Collins", "Eric Clapton", "埃里克克莱普顿", "Carlos Santana", "桑塔纳", "Norah Jones", "诺拉琼斯",
                            "Diana Krall", "Michael Bublé", "迈克尔布雷", "Frank Sinatra", "弗兰克辛纳屈", "Louis Armstrong", "路易斯阿姆斯特朗",
                            "Ella Fitzgerald", "Billie Holiday", "Nina Simone", "Aretha Franklin", "艾瑞莎弗兰克林", "Stevie Wonder", "史提夫汪达",
                            "Ray Charles", "雷查尔斯", "Marvin Gaye", "Al Green", "James Brown", "詹姆斯布朗", "B.B. King", "Muddy Waters",
                            "Johnny Cash", "约翰尼卡什", "Dolly Parton", "多莉帕顿", "Shania Twain", "仙妮亚唐恩", "Faith Hill", "Tim McGraw",
                            "Luke Bryan", "Blake Shelton", "Carrie Underwood", "Keith Urban", "Florida Georgia Line", "Dan + Shay", "Kacey Musgraves"]),
        (RegionTag(.latin), ["Shakira", "夏奇拉", "Enrique Iglesias", "安立奎", "Ricky Martin", "瑞奇马丁", "Marc Anthony", "Luis Fonsi", "Daddy Yankee",
                             "J Balvin", "Maluma", "Bad Bunny", "坏痞兔", "Karol G", "Anitta", "Rosalía", "罗莎莉亚", "Jennifer Lopez", "詹妮弗洛佩兹", "洛佩兹",
                             "Gloria Estefan", "Selena Quintanilla", "Juanes", "Maná", "Mana", "Alejandro Sanz", "David Bisbal", "Pablo Alborán",
                             "Sebastián Yatra", "Camilo", "Manuel Turizo", "Ozuna", "Nicky Jam", "Wisin & Yandel", "Don Omar", "Zion & Lennox",
                             "Farruko", "Anuel AA", "Myke Towers", "Rauw Alejandro", "Feid", "Peso Pluma", "Christian Nodal", "Ángela Aguilar",
                             "Becky G", "Natti Natasha", "Lele Pons", "Danna Paola", "Thalía", "Paulina Rubio", "Belinda", "Anahí",
                             "RBD", "CNCO", "Morat", "Reik", "Sin Bandera", "Camila", "Ha*Ash", "Jesse & Joy", "Carlos Vives", "Fonseca",
                             "Silvana Estrada", "Natalia Lafourcade", "Mon Laferte", "Julieta Venegas", "Ximena Sariñana", "Carla Morrison",
                             "Jorge Drexler", "Gustavo Cerati", "Soda Stereo", "Fito Páez", "Andrés Calamaro", "Los Fabulosos Cadillacs",
                             "Caetano Veloso", "Gilberto Gil", "Chico Buarque", "Milton Nascimento", "Elis Regina", "Gal Costa", "Maria Bethânia",
                             "Djavan", "Ivan Lins", "João Gilberto", "Tom Jobim", "Vinicius de Moraes", "Astrud Gilberto", "Stan Getz",
                             "Sergio Mendes", "Bebel Gilberto", "Marisa Monte", "Lenine", "Seu Jorge", "Criolo", "Emicida", "Pabllo Vittar",
                             "Luísa Sonza", "Ludmilla", "IZA", "Gloria Groove", "Jão", "Vitão", "Melim", "Anavitória", "Lagum", "Natiruts"]),
        (RegionTag(.tpop), ["Palmy", "Bird Thongchai", "ธงไชย แมคอินไตย์", "Stamp Apiwat", "Violette Wautier", "Milli", "F.Hero", "Three Man Down",
                            "Tilly Birds", "Bowkylion", "Ink Waruntorn", "Jeff Satur", "Bright Vachirawit", "Win Metawin", "Billkin", "PP Krit",
                            "Bodyslam", "Big Ass", "Potato", "Cocktail", "Getsunova", "Klear", "Paradox", "Slot Machine", "Tattoo Colour",
                            "Scrubb", "Moving and Cut", "Whal & Dolph", "Dept", "Safeplanet", "Yented", "Anatomy Rabbit", "Blackbeans",
                            "Num Kala", "Pongkool Suebsung", "Labanoon", "Clash", "Silly Fools", "Retrospect", "Sweet Mullet", "The Mousses",
                            "Lomosonic", "TaitosmitH", "Mahahing", "มนต์แคน แก่นคูน", "Monkaen Kaenkoon", "Tai Orathai", "ต่าย อรทัย",
                            "Siriporn Ampaipong", "ศิริพร อำไพพงษ์", "Jintara Poonlarp", "จินตหรา พูนลาภ", "Mike Phiromphon", "ไมค์ ภิรมย์พร",
                            "Yinglee Srijumpol", "หญิงลี ศรีจุมพล", "Baitoey R-Siam", "ใบเตย อาร์สยาม", "Kratae R-Siam", "กระแต อาร์สยาม",
                            "Lamyai Haithongkham", "ลำไย ไหทองคำ", "Phu Tai", "ก้อง ห้วยไร่", "Kong Huairai", "Sorn Sinchai", "ศร สินชัย"]),
        (RegionTag(.vpop), ["Sơn Tùng M-TP", "Son Tung M-TP", "Hoang Thuy Linh", "Hoàng Thùy Linh", "My Tam", "Mỹ Tâm", "Dong Nhi", "Đông Nhi",
                            "Noo Phuoc Thinh", "Noo Phước Thịnh", "Bich Phuong", "Bích Phương", "Den Vau", "Đen Vâu", "Suboi", "AMEE",
                            "Duc Phuc", "Đức Phúc", "Hoa Minzy", "Hòa Minzy", "K-ICM", "HIEUTHUHAI", "tlinh", "Wren Evans", "Vu Cat Tuong", "Vũ Cát Tường",
                            "Tien Tien", "Tiên Tiên", "Ngot", "Ngọt", "Ca Hoi Hoang", "Cá Hồi Hoang", "Chillies", "Da LAB",
                            "JustaTee", "Binz", "Rhymastic", "Karik", "Wowy", "LK", "Dang Khoi", "Đăng Khôi", "Khanh Phuong", "Khánh Phương",
                            "Lam Truong", "Lam Trường", "Dan Truong", "Đan Trường", "Ung Hoang Phuc", "Ưng Hoàng Phúc", "Bao Thy", "Bảo Thy",
                            "Miu Le", "Miu Lê", "Huong Tram", "Hương Tràm", "Van Mai Huong", "Văn Mai Hương", "Trung Quan", "Trung Quân",
                            "Quoc Thien", "Quốc Thiên", "Le Hieu", "Lê Hiếu", "Ha Anh Tuan", "Hà Anh Tuấn", "Pham Quynh Anh", "Phạm Quỳnh Anh",
                            "Ho Ngoc Ha", "Hồ Ngọc Hà", "Thu Minh", "Thanh Thao", "Thanh Thảo", "Cam Ly", "Cẩm Ly", "Dan Nguyen", "Đan Nguyên"]),
        (RegionTag(.sea), ["Yuna", "Zee Avi", "Faizal Tahir", "Siti Nurhaliza", "Aizat Amdan", "Hujan", "Bunkface", "Estranged", "Alleycats",
                           "Sheila Majid", "XPDC", "Amy Search", "M. Nasir", "Jamal Abdillah", "Sudirman",
                           "P. Ramlee", "Saloma", "Rafeah Buang", "Sharifah Aini", "Anuar Zain", "Ziana Zain", "Ning Baizura", "Jaclyn Victor",
                           "Stacy", "Hafiz Suip", "Shila Amzah", "茜拉", "Ernie Zakri", "Syamel", "Naim Daniel", "Hael Husaini", "Dayang Nurfaizah",
                           "Gentle Bones", "Charlie Lim", "Sezairi", "Inch Chua", "The Sam Willows", "Linying", "Shigga Shay", "Fariz Jabba",
                           "Aisyah Aziz", "Iman Fandi", "Jasmine Sokko", "Benjamin Kheng", "Narelle Kheng", "Tabitha Nauser", "Shye", "YAØ",
                           "Raisa", "Isyana Sarasvati", "Afgan", "Tulus", "Noah", "Dewa 19", "Sheila On 7", "Rich Brian", "NIKI", "Stephanie Poetri",
                           "Hindia", "Feast", "Pamungkas", "Ardhito Pramono", "Sal Priadi", "Nadin Amizah", "Lyodra", "Tiara Andini", "Ziva Magnolya",
                           "Mahalini", "Keisya Levronka", "Brisia Jodie", "Marion Jola", "Ghea Indrawari", "Yura Yunita", "Andien", "Rossa",
                           "Agnez Mo", "Anggun", "Krisdayanti", "Titi DJ", "Vina Panduwinata", "Chrisye", "Iwan Fals", "Slank", "Gigi", "Padi",
                           "Ungu", "Peterpan", "Ariel Noah", "Judika", "Once Mekel", "Ari Lasso", "Glenn Fredly", "Tompi", "Maliq & D'Essentials",
                           "Lea Salonga", "Sarah Geronimo", "Regine Velasquez", "Gary Valenciano", "Ben&Ben", "SB19", "BINI", "Moira Dela Torre",
                           "Zack Tabudlo", "Arthur Nery", "December Avenue", "Eraserheads", "Rivermaya", "Pops Fernandez", "Martin Nievera",
                           "KZ Tandingan", "Morissette", "Yeng Constantino", "Bamboo", "Parokya ni Edgar", "IV of Spades", "Munimuni", "Lola Amour",
                           "Cup of Joe", "Adie", "Juan Karlos", "JK Labajo", "Clara Benin", "Rico Blanco", "Ely Buendia", "Francis Magalona",
                           "Sai Sai Kham Leng", "Ni Ni Khin Zaw", "Phyu Phyu Kyaw Thein", "Hayma Ne Win", "R Zarni", "Wai La", "Sithu Lwin",
                           "VannDa", "Laura Mam", "Preap Sovath", "Meas Soksophea", "Khemarak Sereymon", "Nop Bayyareth", "Sokun Nisa",
                           "Alexandra Bounxouei", "Cells", "Aluna", "Sophana", "Taiy Akard", "Kardamom", "Oudom Souphanthavong"]),
        (RegionTag(.cpop, .cantonese), ["Eason Chan", "陈奕迅", "Jacky Cheung", "张学友", "Andy Lau", "刘德华", "Leon Lai", "黎明", "Aaron Kwok", "郭富城",
                                        "Leslie Cheung", "张国荣", "Anita Mui", "梅艳芳", "Sammi Cheng", "郑秀文", "Miriam Yeung", "杨千嬅", "Joey Yung", "容祖儿",
                                        "Hacken Lee", "李克勤", "Alan Tam", "谭咏麟", "George Lam", "林子祥", "Danny Chan", "陈百强", "Priscilla Chan", "陈慧娴",
                                        "Sally Yeh", "叶蒨文", "Grasshopper", "草蜢", "Dear Jane", "MC Cheung", "张天赋", "Keung To", "姜涛", "Beyond", "Twins",
                                        "Kelly Chen", "陈慧琳", "Gigi Leung", "梁咏琪", "Fiona Sit", "薛凯琪", "Stephy Tang", "邓丽欣", "Theresa Fu", "傅颖",
                                        "Charlene Choi", "蔡卓妍", "Gillian Chung", "钟欣桐", "Sherman Chung", "钟舒漫", "Kary Ng", "吴雨霏", "Janice Vidal", "卫兰",
                                        "Jill Vidal", "卫诗", "Justin Lo", "侧田", "Ken Hung", "洪卓立", "Hins Cheung", "张敬轩", "Alfred Hui", "许廷铄",
                                        "Hubert Wu", "胡鸿钧", "Fred Cheng", "郑俊弘", "Phil Lam", "林奕匡", "AGA", "江海迦", "JW", "王灏儿", "Gin Lee", "李幸倪",
                                        "Supper Moment", "RubberBand", "per se", "Serrini", "C AllStar", "Kolor", "ToNick", "Dusty Bottle", "The Hertz",
                                        "Terence Lam", "林家谦", "Gareth.T", "汤令山", "Moon Tang", "邓凯文", "Kiri T", "谢晓盈", "Cloud Wan", "云浩影",
                                        "Ian Chan", "陈卓贤", "Anson Lo", "卢瀚霆", "Edan Lui", "吕爵安", "Jer Lau", "柳应廷", "Jeremy Lee", "李骏杰",
                                        "Anson Kong", "江𤒹生", "Frankie Chan", "陈瑞辉", "Stanley Yau", "邱士缙", "Alton Wong", "王智德", "Lokman Yeung", "杨乐文",
                                        "Tiger Yau", "邱傲然", "Fatboy", "梁业", "Dee Gor", "何启华", "Poki Ng", "吴保锜", "郭嘉骏"]),
        (RegionTag(.cpop, .mandarin), ["Jay Chou", "周杰伦", "JJ Lin", "林俊杰", "G.E.M.", "邓紫棋", "A-Lin", "黄丽玲", "Hebe Tien", "田馥甄",
                                       "Yoga Lin", "林宥嘉", "Faye Wong", "王菲", "Na Ying", "那英", "Sandy Lam", "林忆莲", "Karen Mok", "莫文蔚",
                                       "Jolin Tsai", "蔡依林", "Elva Hsiao", "萧亚轩", "Cyndi Wang", "王心凌", "Angela Chang", "张韶涵", "Rainie Yang", "杨丞琳",
                                       "Show Lo", "罗志祥", "Wang Leehom", "王力宏", "David Tao", "陶喆", "Khalil Fong", "方大同", "Gary Chaw", "曹格",
                                       "Fish Leong", "梁静茹", "Stefanie Sun", "孙燕姿", "Tanya Chua", "蔡健雅", "Cheer Chen", "陈绮贞", "Mayday", "五月天",
                                       "Sodagreen", "苏打绿", "FIR", "飞儿乐团", "S.H.E", "Wakin Chau", "周华健", "Jonathan Lee", "李宗盛", "Harlem Yu", "庾澄庆",
                                       "A-Mei", "张惠妹", "Hua Chenyu", "华晨宇", "Joker Xue", "薛之谦", "Mao Buyi", "毛不易", "Zhou Shen", "周深",
                                       "Jackson Wang", "王嘉尔", "Lay Zhang", "张艺兴", "Luhan", "鹿晗", "Kris Wu", "吴亦凡", "Tao Huang", "黄子韬",
                                       "Victoria Song", "宋茜", "Kun Cai", "蔡徐坤", "Xiao Zhan", "肖战", "Wang Yibo", "王一博", "TFBOYS", "Roy Wang", "王源",
                                       "Karry Wang", "王俊凯", "Jackson Yee", "易烊千玺", "Penny Tai", "戴佩妮", "Namewee", "黄明志", "Eric Moo", "巫启贤",
                                       "Michael Wong", "光良", "Victor Wong", "品冠", "Ah Niu", "阿牛", "Rynn Lim", "林宇中", "Nicholas Teo", "张栋梁",
                                       "Olivia Ong", "王俪婷", "Kit Chan", "陈洁仪", "Joi Chua", "蔡淳佳", "By2", "Derrick Hoh", "何维健", "Shi Xin Hui", "石欣卉",
                                       "GAI", "VaVa", "Tizzy T", "PG One", "布瑞吉", "Jony J", "满舒克", "艾福杰尼", "黄旭",
                                       "李荣浩", "汪苏泷", "许嵩", "徐良", "后弦", "胡夏", "郁可唯", "张靓颖", "李宇春", "周笔畅", "何洁", "尚雯婕",
                                       "谭维维", "袁娅维", "Tia Ray", "吉克隽逸", "阿兰", "Alan Dawa Dolma", "降央卓玛", "乌兰托娅", "凤凰传奇",
                                       "筷子兄弟", "羽泉", "水木年华", "黑豹乐队", "唐朝乐队", "崔健", "窦唯", "何勇", "张楚", "许巍", "朴树",
                                       "郑钧", "汪峰", "孙楠", "韩红", "韩磊", "腾格尔", "刘欢", "毛阿敏", "韦唯", "田震", "那英", "孙悦",
                                       "蔡琴", "费玉清", "邓丽君", "Teresa Teng", "凤飞飞", "甄妮", "徐小凤"]),
        (RegionTag(.other), ["Arijit Singh", "Shreya Ghoshal", "Sonu Nigam", "Lata Mangeshkar", "Kishore Kumar", "Mohammed Rafi",
                             "Asha Bhosle", "Kumar Sanu", "Udit Narayan", "Alka Yagnik", "Sunidhi Chauhan", "Neha Kakkar", "Badshah",
                             "Yo Yo Honey Singh", "Diljit Dosanjh", "Sidhu Moose Wala", "Anirudh Ravichander", "A.R. Rahman",
                             "Ilaiyaraaja", "Pritam", "Shankar Mahadevan", "Hariharan", "K.S. Chithra", "S.P. Balasubrahmanyam",
                             "Atif Aslam", "Rahat Fateh Ali Khan", "Nusrat Fateh Ali Khan", "Abida Parveen", "Ali Zafar", "Momina Mustehsan"]),
    ]
    private static let knownArtists: [String: RegionTag] = {
        var d: [String: RegionTag] = [:]
        for (t, names) in knownLists { for n in names { d[normName(n)] = t } }
        return d
    }()
    /// 歌手任一写法（主名/原名/合唱拆分）命中内置表即定地区
    static func knownArtist(_ names: [String]) -> RegionTag? {
        for n in names {
            if let t = knownArtists[normName(n)] { return t }
            for part in n.components(separatedBy: CharacterSet(charactersIn: "&、,/+")) {
                let p = part.trimmed
                if !p.isEmpty, let t = knownArtists[normName(p)] { return t }
            }
        }
        return nil
    }

    /// MusicBrainz 国家代码 → 地区。新加坡/马来西亚华语歌手靠内置表与汉字名先行，不在这里抢。
    static func countryRegion(_ code: String?) -> MusicRegion? {
        guard let c = code?.uppercased(), !c.isEmpty else { return nil }
        switch c {
        case "CN", "TW", "HK", "MO": return .cpop
        case "KR", "KP": return .kpop
        case "JP": return .jpop
        case "TH": return .tpop
        case "VN": return .vpop
        case "MY", "SG", "ID", "PH", "MM", "KH", "LA", "BN", "TL": return .sea
        case "ES", "PT", "BR", "MX", "AR", "CO", "CL", "PE", "VE", "EC", "BO", "PY", "UY", "GT", "CU", "DO", "PR", "PA", "CR", "HN", "SV", "NI": return .latin
        case "US", "GB", "CA", "AU", "NZ", "IE", "DE", "FR", "IT", "NL", "BE", "CH", "AT", "SE", "NO", "DK", "FI", "IS",
             "PL", "CZ", "SK", "HU", "RO", "BG", "GR", "HR", "SI", "RS", "BA", "ME", "MK", "AL", "EE", "LV", "LT", "LU", "MT", "CY": return .west
        default: return nil   // 印度等无对应分类归其他，不乱塞
        }
    }
    /// 语言标记 → 地区；zh/en 是名字写法不算国籍，故不认
    static func langRegion(_ lang: String?) -> MusicRegion? {
        guard let l = lang?.lowercased(), !l.isEmpty else { return nil }
        switch l {
        case "ko": return .kpop
        case "ja": return .jpop
        case "th": return .tpop
        case "vi": return .vpop
        case "ms", "id", "fil", "tl", "my", "km", "lo": return .sea
        case "es", "pt": return .latin
        default: return nil
        }
    }
}

// MARK: - 存储与后台计算

@MainActor
final class MusicRegions: ObservableObject {
    static let shared = MusicRegions()

    /// 歌名 id → 分类代码
    @Published private(set) var byTrack: [String: String] = [:]
    private let artistKey = "music.region.artist"   // 歌手主名小写 → 代码
    private let albumKey = "music.region.album"     // 专辑 key → 代码
    private(set) var manualArtist: [String: String]
    private(set) var manualAlbum: [String: String]
    private var task: Task<Void, Never>?
    private static var file: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("music-regions.json")
    }

    private init() {
        manualArtist = (UserDefaults.standard.dictionary(forKey: artistKey) as? [String: String]) ?? [:]
        manualAlbum = (UserDefaults.standard.dictionary(forKey: albumKey) as? [String: String]) ?? [:]
        if let d = try? Data(contentsOf: Self.file), let m = try? JSONDecoder().decode([String: String].self, from: d) { byTrack = m }
    }

    func tag(_ t: MusicTrack) -> RegionTag? { byTrack[t.id].flatMap(RegionTag.init(code:)) }

    /// 一张专辑的分类：多数歌的分类
    func tag(album a: MusicAlbum) -> RegionTag? {
        var c: [String: Int] = [:]
        for t in a.tracks { if let x = byTrack[t.id] { c[x, default: 0] += 1 } }
        return c.max { $0.value < $1.value }.flatMap { RegionTag(code: $0.key) }
    }
    func tag(artist name: String) -> RegionTag? {
        let albums = MusicStore.shared.albums.filter { $0.artist == name }
        var c: [String: Int] = [:]
        for a in albums { for t in a.tracks { if let x = byTrack[t.id] { c[x, default: 0] += 1 } } }
        return c.max { $0.value < $1.value }.flatMap { RegionTag(code: $0.key) }
    }
    func manualTag(artist name: String) -> RegionTag? { manualArtist[name.lowercased()].flatMap(RegionTag.init(code:)) }
    func manualTag(album key: String) -> RegionTag? { manualAlbum[key].flatMap(RegionTag.init(code:)) }

    /// nil = 改回自动
    func setArtist(_ name: String, _ t: RegionTag?) {
        manualArtist[name.lowercased()] = t?.code
        UserDefaults.standard.set(manualArtist, forKey: artistKey)
        schedule(delay: 0)
    }
    func setAlbum(_ key: String, _ t: RegionTag?) {
        manualAlbum[key] = t?.code
        UserDefaults.standard.set(manualAlbum, forKey: albumKey)
        schedule(delay: 0)
    }

    /// 片库变了：防抖后在后台重算
    func schedule(delay: Double = 2) {
        task?.cancel()
        task = Task { @MainActor in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await MenuGate.waitClosed()
            let store = MusicStore.shared
            // 主线程只做快照（别名表、专辑 key 是主线程的东西）
            let ins: [RegionInput] = store.musicTracks.map { t in
                RegionInput(id: t.id, artist: ArtistAlias.canon(MusicCoverSearch.cleanArtist(t.albumArtistName)).lowercased(), albumKey: t.albumKey,
                            names: [t.albumArtistName, t.artist], album: t.albumTitle, title: t.title, genre: t.genre,
                            path: (t.file.path.contains("/") ? (t.file.path as NSString).deletingLastPathComponent : "") + "/" + (t.dir ?? ""))
            }
            var itunes: [String: String] = [:]
            for (k, v) in (UserDefaults.standard.dictionary(forKey: ArtistAlias.genreKey) as? [String: String]) ?? [:] {
                itunes[ArtistAlias.canon(k).lowercased()] = v
            }
            // 1.23.341 歌手身份快照：MusicBrainz 国家（别名查询顺带存的）+ 韩/日语言标记，不额外联网
            let mbInfo = (UserDefaults.standard.dictionary(forKey: MusicBio.infoKey) as? [String: [String: String]]) ?? [:]
            var countries: [String: String] = [:]
            var langs: [String: String] = [:]
            for canon in Set(ins.map(\.artist)) {
                if let mbid = ArtistAlias.shared.mbids[canon], let c = mbInfo[mbid]?["country"], !c.isEmpty {
                    countries[canon] = c
                }
                for n in ArtistAlias.shared.names(of: canon) {
                    if let l = ArtistAlias.shared.langs[RegionGuess.normName(n)], l == "ko" || l == "ja" { langs[canon] = l; break }
                }
            }
            let ma = manualArtist, mb = manualAlbum
            let result = await Task.detached(priority: .utility) {
                RegionCompute.run(ins, manualArtist: ma, manualAlbum: mb, itunes: itunes, countries: countries, langs: langs)
            }.value
            guard !Task.isCancelled else { return }
            if result != byTrack {
                await MenuGate.waitClosed()
                byTrack = result
                let f = Self.file
                Task.detached(priority: .background) { if let d = try? JSONEncoder().encode(result) { try? d.write(to: f, options: .atomic) } }
            }
        }
    }
}

struct RegionInput: Sendable {
    var id: String
    var artist: String          // 主名小写
    var albumKey: String
    var names: [String]
    var album: String
    var title: String
    var genre: String?
    var path: String
}

enum RegionCompute {
    static func run(_ ins: [RegionInput], manualArtist: [String: String], manualAlbum: [String: String],
                    itunes: [String: String], countries: [String: String], langs: [String: String]) -> [String: String] {
        struct Votes {
            var genreStrong: [RegionTag: Int] = [:]
            var genreWeak: [RegionTag: Int] = [:]
            var pathStrong: [RegionTag: Int] = [:]
            var pathWeak: [RegionTag: Int] = [:]
            var nameScript: [RegionGuess.Script: Int] = [:]
            var titleScript: [RegionGuess.Script: Int] = [:]
            var subs: [MusicCSub: Int] = [:]
            var names: Set<String> = []
            var tracks = 0
        }
        var byArtist: [String: Votes] = [:]
        var albumGenre: [String: [RegionTag: Int]] = [:]   // 只记强流派
        var albumCount: [String: Int] = [:]
        var pathMemo: [String: (tag: RegionTag, strong: Bool)?] = [:]
        for t in ins {
            autoreleasepool {
                var v = byArtist[t.artist] ?? Votes()
                v.tracks += 1
                v.names.formUnion(t.names)
                v.names.insert(t.artist)
                if let g = RegionGuess.fromGenre(t.genre) {
                    if g.strong {
                        v.genreStrong[RegionTag(g.tag.region), default: 0] += 1
                        albumGenre[t.albumKey, default: [:]][g.tag, default: 0] += 1
                    } else {
                        v.genreWeak[RegionTag(g.tag.region), default: 0] += 1
                    }
                    if let sub = g.tag.sub { v.subs[sub, default: 0] += 1 }
                }
                albumCount[t.albumKey, default: 0] += 1
                let p: (tag: RegionTag, strong: Bool)?
                if let m = pathMemo[t.path] { p = m } else { p = RegionGuess.fromPath(t.path); pathMemo[t.path] = p }
                if let p {
                    if p.strong { v.pathStrong[RegionTag(p.tag.region), default: 0] += 1 }
                    else { v.pathWeak[RegionTag(p.tag.region), default: 0] += 1 }
                    if let sub = p.tag.sub { v.subs[sub, default: 0] += 1 }
                }
                // 歌手名与歌名/专辑名分开记：汉字只认歌手名，中文译名歌名不算华语
                for n in t.names { for sc in RegionGuess.scripts(n) { v.nameScript[sc, default: 0] += 1 } }
                for sc in RegionGuess.scripts(t.album) { v.titleScript[sc, default: 0] += 1 }
                for sc in RegionGuess.scripts(t.title) { v.titleScript[sc, default: 0] += 1 }
                byArtist[t.artist] = v
            }
        }
        // 确定性取最高票：同票按固定地区顺序，不随字典遍历漂移
        func topTag(_ d: [RegionTag: Int]) -> (tag: RegionTag, votes: Int)? {
            let order = MusicRegion.allCases
            return d.max { a, b in
                a.value != b.value ? a.value < b.value
                    : (order.firstIndex(of: a.key.region) ?? 99) > (order.firstIndex(of: b.key.region) ?? 99)
            }.map { ($0.key, $0.value) }
        }
        func topSub(_ d: [MusicCSub: Int]) -> MusicCSub? {
            guard let m = d.max(by: { $0.value < $1.value }), m.value > 0 else { return nil }
            return m.key
        }

        var artistTag: [String: RegionTag] = [:]
        var identity: Set<String> = []   // 身份已定（手动/内置表/国家/语言/Apple 强流派）：单曲流派不得改判
        for (a, v) in byArtist {
            if let m = manualArtist[a].flatMap(RegionTag.init(code:)) {
                artistTag[a] = m; identity.insert(a); continue
            }
            let hanName = (v.nameScript[.han] ?? 0) > 0
            let latinName = (v.nameScript[.latin] ?? 0) > 0
            let hangulKanaName = (v.nameScript[.hangul] ?? 0) > 0 || (v.nameScript[.kana] ?? 0) > 0
            var tag: RegionTag?
            // 1) 内置国籍表（含外国歌手中文译名、新马华语歌手）
            if let known = RegionGuess.knownArtist(Array(v.names)) {
                tag = RegionTag(known.region, known.sub ?? topSub(v.subs)); identity.insert(a)
            }
            // 2) MusicBrainz 国家；新马汉字名歌手多为华语，留给后面文字判定
            if tag == nil, let code = countries[a], let r = RegionGuess.countryRegion(code) {
                let upper = code.uppercased()
                if !(r == .sea && (upper == "SG" || upper == "MY") && hanName && !hangulKanaName) {
                    var sub = topSub(v.subs)
                    if r == .cpop, sub == nil { sub = (upper == "HK" || upper == "MO") ? .cantonese : .mandarin }
                    tag = RegionTag(r, sub); identity.insert(a)
                }
            }
            // 3) 韩/日语言标记
            if tag == nil, let r = RegionGuess.langRegion(langs[a]) {
                tag = RegionTag(r); identity.insert(a)
            }
            // 4) Apple Music 强流派（K-Pop/Mandopop 等；弱词 chinese 不算）
            if tag == nil, let g = itunes[a].flatMap({ RegionGuess.fromGenre($0) }), g.strong {
                tag = RegionTag(g.tag.region, g.tag.sub ?? topSub(v.subs)); identity.insert(a)
            }
            // 5) 文件强流派过半；弱华语词只在汉字名时并入华语票
            if tag == nil {
                var votes = v.genreStrong
                if hanName, let weak = v.genreWeak[RegionTag(.cpop)] {
                    votes[RegionTag(.cpop), default: 0] += weak
                }
                let tagged = v.genreStrong.values.reduce(0, +) + v.genreWeak.values.reduce(0, +)
                if let best = topTag(votes), tagged > 0, best.votes * 2 >= tagged {
                    tag = RegionTag(best.tag.region, topSub(v.subs))
                }
            }
            // 6) 严格文字判定；文件夹强信号（非华语）可盖过拉丁默认欧美与汉字名误判
            if tag == nil {
                var r = scriptRegion(name: v.nameScript, title: v.titleScript)
                if let best = topTag(v.pathStrong), v.tracks > 0, best.votes * 2 >= v.tracks,
                   best.tag.region != .cpop, r == nil || r == .west || r == .cpop {
                    r = best.tag.region
                }
                // 华语文件夹只填空：歌手名拉丁/谚文/假名时不进华语
                if r == nil, !latinName, !hangulKanaName,
                   let best = topTag(v.pathWeak), best.tag.region == .cpop,
                   v.tracks > 0, best.votes * 2 >= v.tracks {
                    r = .cpop
                }
                tag = RegionTag(r ?? .other, topSub(v.subs))
            }
            artistTag[a] = tag ?? RegionTag(.other)
        }

        var out: [String: String] = [:]
        out.reserveCapacity(ins.count)
        for t in ins {
            if let m = manualAlbum[t.albumKey] { out[t.id] = m; continue }
            var tag = artistTag[t.artist] ?? RegionTag(.other)
            if !identity.contains(t.artist) {
                // 专辑强流派过半盖过歌手（合辑/语言专辑）；弱词不改判
                if let g = albumGenre[t.albumKey], let best = topTag(g),
                   best.votes * 2 > (albumCount[t.albumKey] ?? 0),
                   best.tag.region != tag.region || best.tag.sub != nil {
                    tag = best.tag
                }
                // 单曲强流派再盖过专辑；弱华语词（中文/chinese）永不把外国歌手拉进华语
                if let g = RegionGuess.fromGenre(t.genre), g.strong,
                   g.tag.region != tag.region || g.tag.sub != nil {
                    tag = g.tag
                }
            } else if tag.region == .cpop, tag.sub == nil,
                      let g = RegionGuess.fromGenre(t.genre), g.tag.region == .cpop, let sub = g.tag.sub {
                tag = RegionTag(.cpop, sub)   // 身份已定只许细化国语/粤语
            }
            out[t.id] = tag.code
        }
        return out
    }

    /// 严格文字判定：谚文→K-Pop、假名→J-Pop、泰文→T-Pop、缅/高棉/老挝文→东南亚、越南文→V-Pop；
    /// 汉字只认歌手名（歌名中文译名不算）；拉丁名+中文歌名判定不了归其他；拉丁名+拉丁歌名默认欧美。
    static func scriptRegion(name: [RegionGuess.Script: Int], title: [RegionGuess.Script: Int]) -> MusicRegion? {
        func n(_ s: RegionGuess.Script) -> Int { (name[s] ?? 0) * 3 + (title[s] ?? 0) }
        let order: [(RegionGuess.Script, MusicRegion)] = [(.hangul, .kpop), (.kana, .jpop), (.thai, .tpop), (.sea, .sea), (.viet, .vpop)]
        let found: [(MusicRegion, Int)] = order.compactMap { pair in
            let c = n(pair.0)
            return c > 0 ? (pair.1, c) : nil
        }
        if let best = found.max(by: { $0.1 < $1.1 }) {
            // 越南文只看到零星几个字母时（外文名里的 đ 等）不算，汉字名照样算华语
            if best.0 == .vpop, n(.latin) > best.1 * 6 { return (name[.han] ?? 0) > 0 ? .cpop : nil }
            return best.0
        }
        if (name[.han] ?? 0) > 0 { return .cpop }
        if (name[.latin] ?? 0) > 0 {
            // 拉丁名 + 中文歌名/专辑名：多半是外国歌手中文译名，判定不了归其他，不塞华语也不塞欧美
            if (title[.han] ?? 0) > 0, (title[.latin] ?? 0) == 0 { return nil }
            return .west
        }
        if (title[.han] ?? 0) > 0 { return .cpop }   // 歌手名无文字信号时才看歌名汉字
        return nil
    }
}

// MARK: - 主页那一排

struct MusicRegionRow: View {
    @ObservedObject private var regions = MusicRegions.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    @State private var statsCache = MusicDerivedCache<([MusicRegion: Int], [MusicRegion: [String]])>()

    var body: some View {
        let (cnt, covers) = regionStats()
        let list = MusicRegion.allCases.filter { (cnt[$0] ?? 0) > 0 }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("地区").font(.system(size: 18.5, weight: .bold)).padding(.top, 18).padding(.bottom, 7)   // 1.23.288 参考图分区标题 20pt
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(list, id: \.self) { r in
                            NavigationLink(value: MusicRoute.region(r.rawValue)) { card(r, count: cnt[r] ?? 0, covers: covers[r] ?? []) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    /// 每个地区：歌数 + 最常听 / 歌最多的 3 张专辑封面（1.23.69 卡片上叠几张海报）
    private func regionStats() -> ([MusicRegion: Int], [MusicRegion: [String]]) {
        // 全曲库分组统计原来每次 body 都跑；按曲库+地区表+播放次数指纹缓存
        var ph = Hasher(); ph.combine(user.plays.count)
        for (k, v) in user.plays { ph.combine(k); ph.combine(v) }
        var rh = Hasher(); rh.combine(regions.byTrack.count)
        for (k, v) in regions.byTrack { rh.combine(k); rh.combine(v) }
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), ph.finalize(), rh.finalize()])
        return statsCache.get(key) { computeRegionStats() }
    }

    private func computeRegionStats() -> ([MusicRegion: Int], [MusicRegion: [String]]) {
        var c: [MusicRegion: Int] = [:]
        var regOf: [String: MusicRegion] = [:]
        for t in store.musicTracks { if let r = regions.byTrack[t.id].flatMap(RegionTag.init(code:)) { c[r.region, default: 0] += 1; regOf[t.id] = r.region } }
        let plays = MusicUserData.shared.plays
        var best: [MusicRegion: [(String, Int)]] = [:]
        for a in store.albums {
            guard let cover = a.cover else { continue }
            var per: [MusicRegion: Int] = [:]
            for t in a.tracks { if let r = regOf[t.id] { per[r, default: 0] += 1 } }
            guard let top = per.max(by: { $0.value < $1.value }), top.value * 2 > a.tracks.count else { continue }
            let r = top.key
            let score = a.tracks.reduce(0) { $0 + (plays[$1.id] ?? 0) } * 100 + a.tracks.count
            best[r, default: []].append((cover, score))
        }
        return (c, best.mapValues { Array($0.sorted { $0.1 > $1.1 }.map(\.0).prefix(3)) })
    }

    /// 1.23.94 用户：越来越丑，要小——小胶囊卡：左边一张小封面，右边名字 + 首数，玻璃底
    /// 1.23.275 液态玻璃小胶囊：方形小封面 + 名字 / 首数，仍是一排横滑
    private func card(_ r: MusicRegion, count: Int, covers: [String]) -> some View {
        // 1.23.288 参考图：固定 112 × 48 蓝紫玻璃胶囊卡，左边方形小封面 36，右边 地区名 13 / 「3,210 首」11
        HStack(spacing: 8) {
            if let c = covers.first {
                MusicCover(cover: c, size: 36, corner: 9).musicCoverRim(9)
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: r.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 36, height: 36)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                Text("\(MusicLG.count(count)) 首").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 7).padding(.trailing, 10)
        .frame(width: 112, height: 48)
        .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .background { MusicHomeGlass(shape: RoundedRectangle(cornerRadius: 25, style: .continuous)) }
    }
}

// MARK: - 地区页：歌手 / 专辑 / 歌曲

struct MusicRegionView: View {
    var region: MusicRegion
    @ObservedObject private var regions = MusicRegions.shared
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    /// 1.23.279 参考图 13：多一个「全部」（歌手 / 专辑 / 歌曲 三块叠在一页），默认打开它；0 歌手 1 专辑 2 歌曲 照旧
    @State private var tab = 3
    /// 华语子分类：nil = 全部（默认国语/粤语都不选，再点已选胶囊取消回 nil）
    @State private var sub: MusicCSub?
    /// 1.23.275 iPad 适配：按实际内容宽 + 宽度类别排列数（手机仍一行三张；分屏变窄也回到三张）
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var organizedCache = MusicDerivedCache<([MusicArtist], [MusicAlbum], [MusicTrack])>()
    private var cols: [GridItem] { MusicLayout.gridColumns(mWidth, hSize) }
    private var w: CGFloat { mWidth > 0 ? MusicLayout.readable(mWidth, hSize) : Device.windowSize.width }

    private func match(_ t: MusicTrack) -> Bool {
        guard let g = regions.tag(t), g.region == region else { return false }
        return sub == nil || g.sub == sub
    }

    var body: some View {
        let (artists, albumsSorted, tracks) = organized()
        ScrollView {
            // 1.23.313 地区页紧凑化（参考图一屏看到 Cover/地区名/按钮/分段/歌手/专辑/歌曲开头）：
            // Cover 卡 34%≈134、地区名 22、播放钮高 38、头像总直径 58、专辑外宽 76、歌曲行 44
            VStack(alignment: .center, spacing: 10) {
                RegionFan(covers: Array(albumsSorted.compactMap(\.cover).prefix(5)), colors: region.colors, width: w)
                VStack(spacing: 2) {
                    Text(region.title).font(.system(size: 22, weight: .heavy))
                    Text("\(MusicLG.count(tracks.count)) 首 · \(MusicLG.count(artists.count)) 位歌手")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
                }
                MusicLGPlayPair(playTitle: "全部播放", shuffleTitle: "随机播放", disabled: tracks.isEmpty,
                                onPlay: { player.play(tracks) }, onShuffle: { player.play(tracks, shuffled: true) })
                    .frame(maxWidth: 268)   // 每颗约 128
                regionTabs
                    .frame(maxWidth: 300)
                if region == .cpop {
                    // 1.23.314 参考图：分类分段已有「全部」，下面只留国语/粤语两颗胶囊，不再多一颗「全部」
                    HStack(spacing: 8) {
                        ForEach(MusicCSub.allCases, id: \.self) { subChip($0.title, $0) }
                    }
                }
                Group {
                    switch tab {
                    case 0: artistGrid(artists)
                    case 1: albumGrid(albumsSorted)
                    case 2: songCard(tracks, limit: nil)
                    default: overview(artists, albumsSorted, tracks)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if tracks.isEmpty {
                    Text("这里还没有歌").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)
            .padding(.bottom, 110)
        }
        // 1.23.303 背景必然可见：旧版 .background(MusicBackdrop()) → TimeMeshBackground
        // 自 1.23.252 起只是 HomeStyle.bg 暖灰纯色（动态背景已取消），所以地区页没背景。
        // 改地区页自带背景（同歌手列表页修法）：深海军蓝底 + 地区封面模糊氛围 + 粉紫蓝光晕，
        // 封面加载失败也还有底色+光晕，不会退回棕灰
        .background { MusicRegionBackdrop(cover: albumsSorted.first { $0.cover != nil }?.cover) }
        .scrollContentBackground(.hidden)
        .environment(\.colorScheme, .dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 全部：歌手一排 → 专辑一排 → 歌曲（前 30 首，查看全部切到歌曲）

    @ViewBuilder private func overview(_ artists: [MusicArtist], _ albums: [MusicAlbum], _ tracks: [MusicTrack]) -> some View {
        if !artists.isEmpty {
            sectionHeader("歌手") { tab = 0 }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(artists.prefix(30)) { a in artistTile(a, side: 50) }   // +玻璃环总直径约 58，5 个横排露下一个
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            .padding(.horizontal, -16)
        }
        if !albums.isEmpty {
            sectionHeader("专辑") { tab = 1 }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(albums.prefix(30)) { a in albumTile(a, side: 66) }   // 外宽约 76
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            .padding(.horizontal, -16)
        }
        if !tracks.isEmpty {
            sectionHeader("歌曲") { tab = 2 }
            songCard(tracks, limit: 30)
        }
    }

    private func sectionHeader(_ title: String, more: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 18.5, weight: .bold))
            Spacer()
            Button(action: more) { MusicLGSeeAll() }.buttonStyle(.plain)
        }
        .padding(.top, 2)   // +VStack 间距 10 = 分区间距 12
    }

    private func artistTile(_ a: MusicArtist, side: CGFloat) -> some View {
        // 1.23.303 常听艺术家同款玻璃环头像（多级兜底），不再单封面+zoom 登记（真机空圆）
        NavigationLink(value: MusicZoom.artistRoute(a.name, "region")) {
            VStack(spacing: 4) {
                MusicHomeArtistAvatar(name: a.name,
                                      candidates: MusicHomeArtistAvatar.candidateCovers(for: a),
                                      side: side)
                Text(ArtistAlias.display(a.name)).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(width: side + 8)
        }
        .buttonStyle(.plain)
    }

    private func albumTile(_ a: MusicAlbum, side: CGFloat?) -> some View {
        NavigationLink(value: MusicZoom.route(a.id, "region")) {
            VStack(alignment: .leading, spacing: 3) {
                MusicCover(cover: a.cover, size: side, corner: 10, gen: (a.title, a.artist))
                    .musicZoomSource(a.id, row: "region", corner: 10)
                    .musicCoverRim(10)
                    .musicRowStaticFrame(10, inset: 5)
                    .padding(.bottom, 3)
                Text(a.title.isEmpty ? "未知专辑" : a.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(ArtistAlias.display(a.artist)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            .frame(width: side.map { $0 + 10 }, alignment: .leading)
        }
        .buttonStyle(.plain)
        .lockedContextMenu { MusicAlbumMenu(album: a) }
    }

    private func artistGrid(_ artists: [MusicArtist]) -> some View {
        let g = MusicLayout.artistGrid(MusicLayout.readable(mWidth, hSize) - 32, hSize, phoneInset: 32 + 28 + 24)    // 1.23.275 iPad 多列
        let side: CGFloat = g.side
        return LazyVGrid(columns: g.cols, spacing: 16) {
            ForEach(artists) { a in
                NavigationLink(value: MusicZoom.artistRoute(a.name, "region")) {
                    // 1.23.302 与歌手列表同款头像组件（多级兜底 + 玻璃环），不再登记 zoom（真机空圆）
                    VStack(spacing: 4) {
                        MusicHomeArtistAvatar(name: a.name,
                                              candidates: MusicHomeArtistAvatar.candidateCovers(for: a),
                                              side: side)
                        Text(ArtistAlias.display(a.name)).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).truncationMode(.tail)
                        Text("\(a.albums.count) 张专辑").font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func albumGrid(_ albums: [MusicAlbum]) -> some View {
        LazyVGrid(columns: cols, spacing: 18) {
            ForEach(albums) { a in albumTile(a, side: nil) }
        }
    }

    /// 歌曲：一张大卡（静态深紫面，长列表不真玻璃），每行 封面 / 歌名 / 歌手 / ▶，细分隔线（长按菜单照旧）
    private func songCard(_ tracks: [MusicTrack], limit: Int?) -> some View {
        let shown: [MusicTrack] = limit.map { Array(tracks.prefix($0)) } ?? tracks
        return LazyVStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                regionSong(t, index: i, all: tracks)
                if i < shown.count - 1 {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 56)
                }
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 10)
        .musicRowStatic(18)
    }

    private func regionSong(_ t: MusicTrack, index i: Int, all: [MusicTrack]) -> some View {
        let now: Bool = player.current?.id == t.id
        return Button { player.play(all, start: i) } label: {
            HStack(spacing: 10) {
                MusicCover(cover: t.cover, size: MusicLG.rowCover, corner: 8).musicCoverRim(8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                        .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                    Text(t.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if now { MusicLGBars(playing: player.playing) } else { MusicRowStaticCircle(icon: "play.fill", size: MusicLG.rowPlay) }
            }
            .frame(minHeight: 44)   // 1.23.333 统一行高（整卡纵 padding 4，视觉行距同 48 档）
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lockedContextMenu { TrackMenu(tracks: [t]) }
    }

    private func organized() -> ([MusicArtist], [MusicAlbum], [MusicTrack]) {
        // 地区分组原来每次 body 全曲库 filter+多轮排序；按曲库+地区表+地区/子分类缓存
        var rh = Hasher(); rh.combine(regions.byTrack.count)
        for (k, v) in regions.byTrack { rh.combine(k); rh.combine(v) }
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), rh.finalize(),
                                   region.rawValue.hashValue, sub?.rawValue.hashValue ?? 0])
        return organizedCache.get(key) { computeOrganized() }
    }

    private func computeOrganized() -> ([MusicArtist], [MusicAlbum], [MusicTrack]) {
        let tracks0 = store.musicTracks.filter(match)
        let ids = Set(tracks0.map(\.id))
        // 1.23.69 整理（用户：点进去乱七八糟）：
        // 专辑按歌手归在一起、新的在前；歌手用片库已合并好的歌手（不出现合作名 / 未知歌手），歌多的在前；歌曲按歌手 → 专辑排
        let albums = store.albums.filter { a in a.tracks.filter { ids.contains($0.id) }.count * 2 > a.tracks.count }
        let albumIds = Set(albums.map(\.id))
        let artists = store.artists.compactMap { a -> (MusicArtist, Int)? in
            guard a.name != "未知歌手", !a.name.isEmpty, !ArtistAlias.isCollab(a.name) else { return nil }
            let mine = a.albums.filter { albumIds.contains($0.id) }
            let n = mine.reduce(0) { $0 + $1.tracks.count }
            return mine.isEmpty ? nil : (MusicArtist(name: a.name, albums: mine), n)
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
        .map(\.0)
        let rank = Dictionary(artists.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        let artistKey: (String) -> Int = { name in rank[name] ?? rank[MusicGrouping.primaryArtist(name)] ?? Int.max }
        let albumsSorted = albums.sorted {
            let a = artistKey($0.artist), b = artistKey($1.artist)
            if a != b { return a < b }
            if $0.artist != $1.artist { return $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
            return ($0.year ?? 0) > ($1.year ?? 0)
        }
        let albumPos = Dictionary(albumsSorted.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var trackAlbum: [String: Int] = [:]
        for a in albumsSorted { for (i, t) in a.tracks.enumerated() { trackAlbum[t.id] = (albumPos[a.id] ?? 0) * 10_000 + i } }
        let tracks = tracks0.sorted { (trackAlbum[$0.id] ?? Int.max) < (trackAlbum[$1.id] ?? Int.max) }
        return (artists, albumsSorted, tracks)
    }

    private func subChip(_ title: String, _ s: MusicCSub) -> some View {
        let on: Bool = sub == s
        // 1.23.314 点国语/粤语筛选，再点同一颗取消（sub=nil 回到全部），切换另一颗直接换
        return Button { sub = on ? nil : s } label: {
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular))
                .padding(.horizontal, 12).frame(height: 26)
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.75))
                .contentShape(Capsule())
                .musicGlassCapsule(on)
                .frame(height: 32)
        }
        .buttonStyle(.plain)
    }

    /// 1.23.279 全部 | 歌手 | 专辑 | 歌曲 一条玻璃分段（选中 = 亮玻璃）
    private var regionTabs: some View {
        GlassGroup(spacing: 2) {
        HStack(spacing: 2) {
            regionTab("全部", 3)
            regionTab("歌手", 0)
            regionTab("专辑", 1)
            regionTab("歌曲", 2)
        }
        .padding(3)
        .background { MusicGlassSurface(shape: Capsule()) }
        }
    }

    private func regionTab(_ title: String, _ v: Int) -> some View {
        let on: Bool = tab == v
        return Button { tab = v } label: {
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
                .frame(maxWidth: .infinity).frame(height: 24)   // +padding 3 分段总高 30
                .contentShape(Capsule())
                .background { if on { MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.35), interactive: true) } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 1.23.279 地区页顶部：前几张专辑封面扇形叠放（中间大，两边依次缩小、往里转），下面淡倒影；只是展示
private struct RegionFan: View {
    var covers: [String]
    var colors: [Color]
    var width: CGFloat

    var body: some View {
        let big: CGFloat = min(134, max(100, width * 0.34))   // 中间卡约占屏宽 34%（1.23.313 紧凑化）
        let order: [Int] = fanOrder(covers.count)
        VStack(spacing: 2) {
        ZStack {
            if covers.isEmpty {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: big, height: big)
                    .musicCoverRim(18)
            }
            ForEach(order, id: \.self) { i in
                let d: CGFloat = slot(i)
                MusicCover(cover: covers[i], size: big, corner: 16)
                    .musicCoverRim(16)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 8)
                    .scaleEffect(max(0.66, 1 - abs(d) * 0.16))
                    .rotation3DEffect(.degrees(Double(d) * -28), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                    .offset(x: d * big * 0.50)
                    .zIndex(10 - Double(abs(d)))
            }
        }
        .frame(height: big + 4)
        // 中间卡倒影（参考图）：翻转封面 + 渐隐 mask，只露上沿一截
        if let c = covers.first {
            MusicCover(cover: c, size: big, corner: 16)
                .scaleEffect(x: 1, y: -1)
                .frame(width: big, height: 26, alignment: .top)
                .clipped()
                .mask { LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom) }
                .opacity(0.5)
        }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 第 0 张放中间，1 左、2 右、3 更左、4 更右
    private func slot(_ i: Int) -> CGFloat {
        if i == 0 { return 0 }
        let n: CGFloat = CGFloat((i + 1) / 2)
        return i % 2 == 1 ? -n : n
    }

    /// 先画外面的，后画中间的
    private func fanOrder(_ n: Int) -> [Int] {
        Array(0..<n).sorted { abs(slot($0)) > abs(slot($1)) }
    }
}

/// 1.23.303 地区页背景：深海军蓝底 + 地区第一张专辑封面全屏模糊氛围 + 粉紫/亮粉/蓝/青光晕
/// （同歌手列表页 MusicArtistListBackdrop 修法 + 主页封面氛围）。底色与光晕不依赖封面加载，
/// 必然可见；封面只叠氛围，加载失败/无封面时仍是深蓝紫+霓虹，不退回暖灰。
private struct MusicRegionBackdrop: View {
    var cover: String?
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: w, height: h).clipped()
                        .blur(radius: 55).saturation(1.05)
                        .scaleEffect(1.08)
                        // 1.23.310 封面层 0.42 只顶部渐隐透出，不整页染色
                        .opacity(0.42)
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                                                     .init(color: .white.opacity(0.85), location: 0.30),
                                                     .init(color: .white.opacity(0.25), location: 0.55),
                                                     .init(color: .clear, location: 0.72)],
                                             startPoint: .top, endPoint: .bottom))
                        .transition(.opacity)
                }
                // 深蓝紫遮罩：顶部透出封面氛围，往下渐深托住卡片区（多段平滑无硬边）
                LinearGradient(stops: [.init(color: MusicHomePalette.baseDeep.opacity(0.45), location: 0),
                                       .init(color: MusicHomePalette.base.opacity(0.65), location: 0.45),
                                       .init(color: MusicHomePalette.baseDeep.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                glow(MusicHomePalette.neonPinkPurple.color, 0.24, x: 0.88, y: 0.02, r: w * 0.85)
                glow(MusicHomePalette.accentPink.color, 0.12, x: -0.08, y: 0.38, r: w * 0.75)
                glow(MusicHomePalette.blue.color, 0.16, x: 1.08, y: 0.42, r: w * 0.80)
                glow(MusicHomePalette.cyan.color, 0.15, x: 0.05, y: 0.92, r: w * 0.70)
                glow(MusicHomePalette.violet.color, 0.20, x: 0.55, y: 0.72, r: w * 0.90)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: cover ?? "") { await load() }
    }

    private func glow(_ c: Color, _ a: Double, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(a), c.opacity(a * 0.35), .clear],
                       center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: r)
    }

    private func load() async {
        guard let cover, !cover.isEmpty else { image = nil; return }
        if let m = ArtworkManager.cached(cover, .hero) ?? ArtworkManager.cached(cover, .thumb) {
            image = m; return
        }
        // 1.23.308 ?? 右侧是同步 autoclosure，不能放 async 调用（307 编译失败根因），拆两步
        var img = await ArtworkManager.shared.image(cover, .hero)
        if img == nil { img = await ArtworkManager.shared.image(cover, .thumb) }
        if Task.isCancelled { return }
        withAnimation(.easeInOut(duration: 0.8)) { image = img }
    }
}

// MARK: - 「修改分类」菜单（歌手页 ⋯、专辑 ⋯）

struct RegionPickMenu: View {
    /// 当前手动设的（nil = 自动）
    var current: RegionTag?
    var set: (RegionTag?) -> Void
    var body: some View {
        LockedMenu {
            Button { set(nil) } label: { Label("自动", systemImage: current == nil ? "checkmark" : "wand.and.stars") }
            Section {
                ForEach(options, id: \.code) { t in
                    Button { set(t) } label: {
                        if current == t { Label(t.title, systemImage: "checkmark") } else { Text(t.title) }
                    }
                }
            }
        } label: { Label("修改分类" + (current.map { "（\($0.title)）" } ?? ""), systemImage: "globe.asia.australia") }
    }
    private var options: [RegionTag] {
        var o = [RegionTag(.cpop), RegionTag(.cpop, .mandarin), RegionTag(.cpop, .cantonese)]
        o += MusicRegion.allCases.filter { $0 != .cpop }.map { RegionTag($0) }
        return o
    }
}
// 1.23.70 build trigger
