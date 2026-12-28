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
        // 1.23.447 取消极光/封面色：地区卡只用中性深海军蓝明暗，不再各地区一种颜色
        [Color(red: 0.090, green: 0.098, blue: 0.224), Color(red: 0.137, green: 0.165, blue: 0.302)]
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
    /// 1.23.390 分类结果版本号：歌手页分组缓存靠它失效（byTrack 条数不变、内容变了也要重算）
    @Published private(set) var regionRevision = 0
    /// 933 地区分类后台计算中（歌手列表顶部显，原全无提示）
    @Published private(set) var computing933 = false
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

    private var published935 = false   // 935 本轮 schedule 已发布结果，异步旧文件不再覆盖
    private init() {
        manualArtist = (UserDefaults.standard.dictionary(forKey: artistKey) as? [String: String]) ?? [:]
        manualAlbum = (UserDefaults.standard.dictionary(forKey: albumKey) as? [String: String]) ?? [:]
        // 935 地区表文件后台读+解码（原 init 主线程同步 Data+JSON，首访卡帧）；
        // 读回时若 schedule 已算出新结果则不覆盖，首帧地区为空随后 revision 刷新
        let f = Self.file
        Task.detached(priority: .utility) {
            guard let d = try? Data(contentsOf: f),
                  let m = try? JSONDecoder().decode([String: String].self, from: d) else { return }
            await MainActor.run {
                let shared = MusicRegions.shared
                guard !shared.published935, shared.byTrack.isEmpty else { return }
                shared.byTrack = m
                shared.regionRevision += 1
            }
        }
    }

    /// 935 等菜单关带超时：MenuGate watchdog 40 秒才解锁，菜单关闭回调丢失时
    /// 地区计算不无限等（原 waitClosed 无上限，computing 一直转）；超时继续，
    /// 代价是结果可能在菜单背后发布、列表轻微重排，好过冻结 40 秒
    private func waitMenuClosed935() async {
        var waited: Double = 0
        while MenuGate.isOpen, waited < 6 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            waited += 0.25
        }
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

    /// 1.23.390 一批歌手的地区（歌手页按国家/地区分组用）：手动改过的优先，
    /// 其余按该歌手全部曲目的分类多数票（既有严格判定结果），判定不了归「其他」；
    /// 一次遍历算完，不逐个歌手全库扫描
    func regions(for artists: [MusicArtist]) -> [String: MusicRegion] {
        var out: [String: MusicRegion] = [:]
        for a in artists {
            if let m = manualTag(artist: a.name) { out[a.name] = m.region; continue }
            var counts: [MusicRegion: Int] = [:]
            for album in a.albums {
                for t in album.tracks {
                    if let g = tag(t) { counts[g.region, default: 0] += 1 }
                }
            }
            // 平票按地区固定顺序取靠前的，结果稳定不跳
            var best: MusicRegion = .other
            var bestCount = 0
            for r in MusicRegion.allCases where (counts[r] ?? 0) > bestCount {
                best = r
                bestCount = counts[r] ?? 0
            }
            out[a.name] = best
        }
        return out
    }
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
            computing933 = true
            defer { computing933 = false }
            await waitMenuClosed935()   // 935 带超时等菜单关
            guard !Task.isCancelled else { return }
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
                await waitMenuClosed935()   // 935 带超时等菜单关
                guard !Task.isCancelled else { return }
                published935 = true
                byTrack = result
                regionRevision += 1
                let f = Self.file
                // 933 落盘失败明说（原 try? 静默，下次启动分类退回旧结果无解释）
                let saved933 = await Task.detached(priority: .background) {
                    guard let d = try? JSONEncoder().encode(result) else { return false }
                    return (try? d.write(to: f, options: .atomic)) != nil
                }.value
                if !saved933 { MusicToast851.shared.show("地区分类没能保存，下次打开会重新计算", seconds: 3.5) }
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
    @State private var statsCache = MusicDerivedCache<([MusicRegion: Int], [MusicRegion: Int], [MusicRegion: [String]])>()
    @Environment(\.colorScheme) private var scheme781   // 781 主页地区排随主页浅/深翻色（深底原样、白底深字浅灰卡）

    var body: some View {
        let (cnt, artists, covers) = regionStats()
        let list = MusicRegion.allCases.filter { (cnt[$0] ?? 0) > 0 }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                // 598 按华语分类代码包 .sec：分区题 20/700、上距 26 下距 12（只此节，覆盖 586 节标题 17）
                Text("地区").font(.system(size: 20, weight: .bold)).padding(.top, 26).padding(.bottom, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {   // 598 .hs 横滑间距 14
                        ForEach(list, id: \.self) { r in
                            NavigationLink(value: MusicRoute.region(r.rawValue)) {
                                card(r, count: cnt[r] ?? 0, artists: artists[r] ?? 0, covers: covers[r] ?? [])
                            }
                            .buttonStyle(MusicHomeCardPressStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    /// 每个地区：歌数 + 最常听 / 歌最多的 3 张专辑封面（1.23.69 卡片上叠几张海报）
    private func regionStats() -> ([MusicRegion: Int], [MusicRegion: Int], [MusicRegion: [String]]) {
        // 全曲库分组统计原来每次 body 都跑；按曲库+地区表+播放次数指纹缓存
        // 935 key 用 regionRevision+playLog 计数（原每 body 全哈希 byTrack+plays 两张大表，key 比计算还贵）
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), user.plays.count,
                                   user.playLog.count, regions.regionRevision])
        return statsCache.get(key) { computeRegionStats() }
    }

    private func computeRegionStats() -> ([MusicRegion: Int], [MusicRegion: Int], [MusicRegion: [String]]) {
        var c: [MusicRegion: Int] = [:]
        var artistSets: [MusicRegion: Set<String>] = [:]
        var regOf: [String: MusicRegion] = [:]
        for t in store.musicTracks {
            guard let r = regions.byTrack[t.id].flatMap(RegionTag.init(code:)) else { continue }
            c[r.region, default: 0] += 1; regOf[t.id] = r.region
            // 598 真实歌手数：专辑歌手优先、去空白小写去重，空名不计
            let raw = [t.albumArtist, Optional(t.artist)].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
            let name = raw
            if !name.isEmpty { artistSets[r.region, default: []].insert(name.lowercased()) }
        }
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
        return (c, artistSets.mapValues(\.count), best.mapValues { Array($0.sorted { $0.1 > $1.1 }.map(\.0).prefix(3)) })
    }

    /// 598 音乐主页底部地区分类按华语分类代码包改（包内无 !important/zoom，单层 CSS 即最终级联）：
    /// .glass 白 12% → 真 Liquid Glass 2.0 Glass.clear 白 tint 垫内容之下；.list 圆角 18；
    /// .row 内边距 9/12 间距 12、封面 44 圆角 9、.t1 15/600、.t2 12 白 55% 上距 2。
    /// 包内 .ar0「3,668 首 · 336 位歌手」两数拆两行防截断，卡高 62→70；卡宽 156 = 12+44+12+76+12，
    /// 76 容「动漫歌曲」15/600 与五位完整千分位数字。真实地区数据、空地区不显示，假项不加，无粉色。
    /// 地区分类页（MusicRegionView 华语详情）602 已按同一代码包替换。
    private func card(_ r: MusicRegion, count: Int, artists: Int, covers: [String]) -> some View {
        HStack(spacing: 12) {
            if let c = covers.first {
                MusicCover(cover: c, size: 44, corner: 9).musicCoverRim(9, enabled: false)   // 644 去玻璃亮边
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: r.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.tail)
                Text("\(MusicLG.count(count)) 首").font(.system(size: 12))
                    .foregroundStyle((scheme781 == .dark ? Color.white : Color.black).opacity(0.55)).monospacedDigit()   // 781
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("\(MusicLG.count(artists)) 位歌手").font(.system(size: 12))
                    .foregroundStyle((scheme781 == .dark ? Color.white : Color.black).opacity(0.55)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(width: 156, height: 70)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background {   // 644 平淡底无玻璃无描边无影；781 白底浅灰卡、深底原白8%
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(scheme781 == .dark ? Color.white.opacity(0.08) : SourceInk759.card)
        }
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
    /// 889 地区页宽只认实际量宽并限 1000（旧 readable 只在 regular 限宽，
    /// compact 宽窗口扇形封面/行卡拉满整屏）
    @Environment(\.musicWidth) private var mWidth
    @State private var organizedCache = MusicDerivedCache<([MusicArtist], [MusicAlbum], [MusicTrack])>()
    private var w: CGFloat { min(mWidth > 0 ? mWidth : Device.windowSize.width, 1000) }

    private func match(_ t: MusicTrack) -> Bool {
        guard let g = regions.tag(t), g.region == region else { return false }
        return sub == nil || g.sub == sub
    }

    // 781 地区页白底，602 自有背景引擎撤（不再喂图）
    var body: some View {
        let (artists, albumsSorted, tracks) = organized()
        let fanCovers = Array(albumsSorted.compactMap(\.cover).prefix(5))
        ScrollView {
            // 602 地区详情页全按华语分类代码包替换（包内无 !important/zoom，单层 CSS 即最终级联）：
            // .car 高 200 中心封面 200 圆角 20、侧卡 84×168 透明度 .75、远卡 60×140 透明度 .45；
            // .ti 26/800 上距 22、.ar0 14 白 65% 上距 4；播放对高 44 间距 10 上距 20
            // （随机白底左/播放全部 645 实心白16%，597 共用件 solidPlay630）；胶囊行上距 14。
            VStack(alignment: .center, spacing: 0) {
                RegionFan(covers: fanCovers, colors: region.colors, width: w)
                Text(region.title).font(.system(size: 26, weight: .heavy))
                    .padding(.top, 22)
                Text("\(MusicLG.count(tracks.count)) 首 · \(MusicLG.count(artists.count)) 位歌手")
                    .font(.system(size: 14)).foregroundStyle(.black.opacity(0.65)).monospacedDigit()   // 781 白底深字
                    .padding(.top, 4)
                MusicWhitePlayPair781(disabled: tracks.isEmpty,   // 781 白底播放对同尺寸（597 共用件白字不可见）
                                    onPlay: { player.play(tracks) },
                                    onShuffle: { player.play(tracks, shuffled: true) })
                    .padding(.top, 20)
                regionChips602
                    .padding(.top, 14)
                Group {
                    switch tab {
                    case 0: artistGrid(artists).padding(.top, 26)
                    case 1: albumGrid(albumsSorted).padding(.top, 26)
                    case 2: songCard(tracks, limit: nil).padding(.top, 26)
                    default: overview(artists, albumsSorted, tracks)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if tracks.isEmpty {
                    Text("这里还没有歌").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 24)
                }
            }
            .padding(.horizontal, 16).padding(.top, 44)   // .main 上距 100 含顶栏，App 顶栏统一 chrome 占位后余约 44
            .frame(maxWidth: 1000)   // 889 iPad 限宽居中（横滑排 -16 出血在限宽内照常；手机不变）
            .frame(maxWidth: .infinity)
            .padding(.bottom, 140)   // .main 下距 140
        }
        .whitePage758()   // 781 地区页白底+light+字号锁定（原封面引擎深底撤）
        .whiteTopBar922()   // 922 顶部白衬底，滚动内容不压标题/状态栏
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 全部：歌手一排 → 专辑一排 → 歌曲（前 30 首，查看全部切到歌曲）

    private func overview(_ artists: [MusicArtist], _ albums: [MusicAlbum], _ tracks: [MusicTrack]) -> some View {
        // 602 .sec 20/700 上距 26 下距 12、.hs 间距 14 边距 16；歌手 .av 72、专辑 .alb 132
        VStack(alignment: .leading, spacing: 0) {
        if !artists.isEmpty {
            sectionHeader("歌手") { tab = 0 }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(artists.prefix(30)) { a in artistTile(a) }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
        if !albums.isEmpty {
            sectionHeader("专辑") { tab = 1 }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(albums.prefix(30)) { a in albumTile(a) }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
        if !tracks.isEmpty {
            sectionHeader("歌曲") { tab = 2 }
            songCard(tracks, limit: 30)
        }
        }
    }

    private func sectionHeader(_ title: String, more: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).musicSubSection597()
            Spacer()
            Button(action: more) {
                Text("查看全部 ›").font(.system(size: 14)).foregroundStyle(.black.opacity(0.5))   // 781 白底深字
                    .contentShape(Rectangle()).hit44(12)   // 935 查看全部命中补满 44（布局不变）
            }.buttonStyle(.plain)
        }
        .padding(.top, 26).padding(.bottom, 12)   // .sec 上距 26 下距 12
    }

    private func artistTile(_ a: MusicArtist) -> some View {
        // 602 .av 宽 72、名 13 上距 7；645 .region-artist 头像去光环，72 圆形照片影0/6/16黑30%（总宽不变）
        NavigationLink(value: MusicZoom.artistRoute(a.name, "region")) {
            VStack(spacing: 7) {
                MusicHomeArtistAvatar(name: a.name,
                                      candidates: MusicHomeArtistAvatar.candidateCovers(for: a),
                                      side: 72, noRing633: true, shadow644: true)
                Text(ArtistAlias.display(a.name)).font(.system(size: 13)).lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
    }

    private func albumTile(_ a: MusicAlbum) -> some View {
        // 602 .alb 宽 132：封面 132 圆角 14、名 14/600 上距 8、次行 12 白 55% 上距 2；645 去白边/框，影0/8/20黑35%
        NavigationLink(value: MusicZoom.route(a.id, "region")) {
            VStack(alignment: .leading, spacing: 0) {
                MusicCover(cover: a.cover, size: 132, corner: 14, gen: (a.title, a.artist))
                    .musicZoomSource(a.id, row: "region", corner: 14)
                    .musicCoverRim(14, enabled: false)   // 645 .region-album img 去白边、.frame 去框
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 8)
                AlbumTitle886(rawTitle: a.title, size: 14, weight: .semibold)   // 886
                    .padding(.top, 8)
                Text(ArtistAlias.display(a.artist)).font(.system(size: 12))
                    .foregroundStyle(.black.opacity(0.55)).lineLimit(1).truncationMode(.tail)   // 781
                    .padding(.top, 2)
            }
            .frame(width: 132, alignment: .leading)
        }
        .buttonStyle(.plain)
        .albumLongPress807(a)   // 807 长按底部弹窗
    }

    private func artistGrid(_ artists: [MusicArtist]) -> some View {
        // 602 歌手 tab 同 .av 72 规格多列（iPad 自适应列数）
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 96), spacing: 14)], spacing: 18) {
            ForEach(artists) { a in artistTile(a) }
        }
    }

    private func albumGrid(_ albums: [MusicAlbum]) -> some View {
        // 602 专辑 tab 同 .alb 132 规格多列（手机两列、iPad 自适应）
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 160), spacing: 14)], spacing: 20) {
            ForEach(albums) { a in albumTile(a) }
        }
    }

    /// 602 歌曲行封面 44 圆角 9、歌名 15/600、次行歌手 12 白 55%、右侧时长 12 + 三点（597 共用行）；
    /// 645 .region-songs 平淡底白8%圆角20无玻璃，分隔线白8%左 66
    private func songCard(_ tracks: [MusicTrack], limit: Int?) -> some View {
        let shown: [MusicTrack] = limit.map { Array(tracks.prefix($0)) } ?? tracks
        return LazyVStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                MusicSubTrackRow597(track: t, subtitle: ArtistAlias.display(t.artist),
                                    trailing: .durationMenu) {
                    player.play(tracks, start: i)
                }
                if i < shown.count - 1 { MusicSubDivider597(opacity: 0.08) }   // 645 分割线白8%
            }
        }
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(SourceInk759.card))   // 781 白底浅灰卡（原 645 白8%）
    }

    private func organized() -> ([MusicArtist], [MusicAlbum], [MusicTrack]) {
        // 地区分组原来每次 body 全曲库 filter+多轮排序；按曲库+地区表+地区/子分类缓存
        // 935 key 用 regionRevision（原每 body 全哈希 byTrack 大表）
        let key = MusicLibKey.mix([MusicLibKey.tracks(store.musicTracks), regions.regionRevision,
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

    /// 602 .chips 一排：全部/歌手/专辑/歌曲 + 竖分隔 + 国语/粤语（华语才有），
    /// 胶囊字 13 内边距 7/13 圆角 16 间距 6，选中白底 #111；645 未选平淡底白10%无亮边、白75%字，
    /// 国语前分隔线白20%（.lang-start::before，上下各留 7）；
    /// 国语/粤语真实筛选，再点已选取消回全部（sub=nil）
    private var regionChips602: some View {
        // 646 四分类（华语六个含分隔线）整排居中不靠边；内容宽于视口时仍可横滑
        GeometryReader { geo in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip602("全部", on: tab == 3) { tab = 3 }
                chip602("歌手", on: tab == 0) { tab = 0 }
                chip602("专辑", on: tab == 1) { tab = 1 }
                chip602("歌曲", on: tab == 2) { tab = 2 }
                if region == .cpop {
                    Rectangle().fill(Color.black.opacity(0.20)).frame(width: 1, height: 16)   // 781 白底分隔翻黑
                        .padding(.leading, 1)   // 645 国语前分隔线白20%，两组之间
                    ForEach(MusicCSub.allCases, id: \.self) { s in
                        chip602(s.title, on: sub == s) { sub = sub == s ? nil : s }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 2)
            .frame(minWidth: geo.size.width + 32, alignment: .center)   // 646 内容不满宽时居中，超宽横滑
        }
        .padding(.horizontal, -16)
        .scrollClipDisabled()
        }
        .frame(height: 34)
    }

    private func chip602(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(on ? Color.white : Color.black.opacity(0.75))   // 781 选中黑胶囊白字、未选深字
                .padding(.horizontal, 13).padding(.vertical, 7)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black)   // 781 选中黑底
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.05))   // 781 未选浅灰平淡底
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .hit44(5)   // 935 筛选胶囊命中 34→44（视觉不变，布局不涨）
    }
}

/// 602 地区页顶部 .car：高 200，中心封面 200×200 圆角 20 阴影，
/// 内侧卡 84×168 上距 16 透明度 .75、外侧卡 60×140 上距 30 透明度 .45，圆角 12；
/// 侧卡竖裁（object-fit cover），无倒影无透视旋转；只是展示。645 中心/占位去玻璃框，影0/18/40黑40%
private struct RegionFan: View {
    var covers: [String]
    var colors: [Color]
    var width: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            if covers.isEmpty {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 200, height: 200)
                    .musicCoverRim(20, enabled: false)   // 645 .region-hero .cover 去玻璃框
                    .shadow(color: .black.opacity(0.4), radius: 20, y: 18)
            }
            ForEach(Array(covers.enumerated()), id: \.offset) { i, c in
                fanCard602(c, slot: slot(i))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 200)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func fanCard602(_ cover: String, slot d: CGFloat) -> some View {
        let a = abs(d)
        if a == 0 {
            MusicCover(cover: cover, size: 200, corner: 20)
                .musicCoverRim(20, enabled: false)   // 645 去玻璃框，只留圆角20+影0/18/40黑40%
                .shadow(color: .black.opacity(0.4), radius: 20, y: 18)
                .zIndex(3)
        } else if a == 1 {
            MusicCover(cover: cover, size: 168, corner: 12)
                .frame(width: 84, height: 168)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(0.75)
                .offset(x: d * 108.5, y: 16)
                .zIndex(2)
        } else {
            MusicCover(cover: cover, size: 140, corner: 12)
                .frame(width: 60, height: 140)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(0.45)
                .offset(x: d * 80.25, y: 30)   // 外侧中心距 160.5 = 2 × 80.25
                .zIndex(1)
        }
    }

    /// 第 0 张放中间，1 左、2 右、3 更左、4 更右
    private func slot(_ i: Int) -> CGFloat {
        if i == 0 { return 0 }
        let n: CGFloat = CGFloat((i + 1) / 2)
        return i % 2 == 1 ? -n : n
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
