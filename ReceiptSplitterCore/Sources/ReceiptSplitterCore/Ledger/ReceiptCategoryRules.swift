import Foundation

/// 这条分类是怎么来的。存进商家记忆时用来区分"用户亲手选的"和"机器猜的"——
/// 用户的选择永远压过机器，且不会被机器覆盖。
public enum ReceiptCategorySource: String, Codable, Sendable {
    case user
    case history
    case merchantRule
    case structureSignal
    case itemVote
    case model
}

public struct ReceiptCategoryGuess: Equatable, Sendable {
    public let category: ReceiptCategory
    public let source: ReceiptCategorySource

    public init(category: ReceiptCategory, source: ReceiptCategorySource) {
        self.category = category
        self.source = source
    }
}

/// 离线的小票分类规则：商家名 → OCR 结构信号 → 商品加权投票，三级都落空才返回
/// nil（交给 LLM 或用户自己选）。
///
/// 三条不变量，改表前先读：
/// 1. **数组顺序就是优先级**，先命中先返回。`merchantRules` 里 dining 出现两次不是
///    笔误：外卖平台（uber eats）必须早于 transport 的 `uber`，而餐馆泛词
///    （cafe/grill/kitchen）必须晚于 home/groceries/other，否则 "BBQ Galore"（烤炉店）、
///    "Kitchen & Bath"（家居）、"World Market"（家居）会被判成餐饮。
/// 2. **英文整词匹配，中文子串匹配**。整词那条正则和 `ItemIconProvider` 同源——
///    当年 "CHUCK STEAK" 被 `tea` 命中就是栽在子串上。中文关键词一律两字以上：
///    "药" 会命中芍药、"面" 会命中洗面奶、"水" 会命中水果。
/// 3. **商家词表和商品词表不能互串**。`shell` 只能当加油站（商品里有 SHELL EGG）、
///    `cafe`/`grill` 只能当餐馆（商品里有 CAFE CURTAIN、BBQ SAUCE）、`coffee` 只在
///    商家名里代表餐饮（COFFEE BEANS 2LB 是杂货）。
public enum ReceiptCategoryRules {
    struct Rule {
        let category: ReceiptCategory
        let keywords: [String]

        init(_ category: ReceiptCategory, _ keywords: [String]) {
            self.category = category
            self.keywords = keywords
        }
    }

    // MARK: - 词表（顺序即优先级）

    static let merchantRules: [Rule] = [
        Rule(.home, [
            "socalgas", "so cal gas", "southern california gas", "pg&e", "pge", "pacific gas", "con edison",
            "southern california edison", "dominion energy", "燃气费", "天然气", "水电费", "电费", "水费", "物业费", "房租",
            // 裸 "hoa" 会整词命中越南店名（Pho Hoa、Hoa Binh Supermarket），必须用多词形。
            "hoa dues", "hoa fee", "hoa payment", "homeowners association", "业主委员会", "物业管理费",
            "xfinity", "comcast", "spectrum", "at&t", "verizon", "t-mobile", "google fiber",
            "public storage", "extra space storage", "waste management", "recology", "republic services",
            "home depot", "lowe's", "lowes", "ace hardware", "harbor freight", "menards", "orchard supply",
            "tractor supply", "sherwin-williams", "floor & decor", "ikea", "wayfair", "west elm",
            "crate & barrel", "crate and barrel", "pottery barn", "cb2", "restoration hardware",
            "living spaces", "ashley furniture", "room & board", "the container store", "homegoods",
            "home goods", "bed bath", "at home", "world market", "cost plus", "williams sonoma",
            "sur la table", "家政", "保洁", "搬家", "装修"
        ]),
        Rule(.dining, [
            "uber eats", "ubereats", "doordash", "door dash", "grubhub", "postmates", "seamless", "caviar",
            "chowbus", "fantuan", "饭团", "hungrypanda", "hungry panda", "熊猫外卖", "ricepo", "bj's restaurant",
            "bjs restaurant", "bj's brewhouse", "coffee bean & tea leaf", "coffee bean and tea leaf",
            "world of beer"
        ]),
        Rule(.transport, [
            "shell", "chevron", "arco", "mobil", "exxon", "valero", "sunoco", "citgo", "phillips 66",
            "conoco", "sinclair", "texaco", "speedway", "quiktrip", "circle k", "wawa", "sheetz",
            "pilot travel", "flying j", "loves travel", "extramile", "am/pm", "ampm", "costco gas",
            "costco gasoline", "gas station", "gasoline", "unleaded", "fuel center", "加油站", "加油", "汽油",
            "tesla supercharger", "supercharger", "chargepoint", "evgo", "electrify america", "充电桩", "uber",
            "lyft", "waymo", "yellow cab", "taxi", "limo", "clipper", "bart", "caltrain", "amtrak",
            "metrolink", "metro transit", "metrocard", "mta", "muni", "septa", "greyhound", "megabus",
            "flixbus", "地铁", "公交", "打车", "出租车", "高铁", "airlines", "airways", "jetblue", "southwest air",
            "alaska air", "spirit airlines", "frontier airlines", "united air", "delta air",
            "american airlines", "parking", "parkwhiz", "spothero", "impark", "laz parking", "ace parking",
            "fastrak", "fas trak", "e-zpass", "ezpass", "toll road", "the toll roads", "停车", "停车场", "过路费",
            "jiffy lube", "valvoline", "midas", "pep boys", "autozone", "o'reilly auto", "napa auto",
            "discount tire", "america's tire", "les schwab", "firestone", "goodyear", "car wash", "洗车",
            "dmv", "smog check"
        ]),
        Rule(.health, [
            "cvs", "walgreens", "rite aid", "duane reade", "pharmacy", "drugstore", "drug store", "goodrx",
            "kaiser", "sutter health", "one medical", "dignity health", "cedars-sinai", "ucla health",
            "quest diagnostics", "labcorp", "urgent care", "clinic", "hospital", "medical center",
            "medical group", "dental", "dentist", "orthodont", "optometr", "vision center", "eye care",
            "physical therapy", "chiropractic", "acupuncture", "gnc", "vitamin shoppe", "24 hour fitness",
            "planet fitness", "la fitness", "equinox", "orangetheory", "crossfit", "yoga studio", "pilates",
            "药房", "药店", "诊所", "医院", "牙科", "中医", "针灸", "体检", "健身房", "健身", "按摩"
        ]),
        Rule(.entertainment, [
            "amc theat", "amc theatres", "regal cinema", "cinemark", "alamo drafthouse", "landmark theat",
            "imax", "cinema", "movie theat", "theatre", "theater", "netflix", "spotify", "hulu", "disney+",
            "disney plus", "hbo max", "paramount+", "peacock tv", "apple tv", "youtube premium",
            "crunchyroll", "iqiyi", "爱奇艺", "腾讯视频", "bilibili", "哔哩哔哩", "twitch", "patreon", "audible",
            "steampowered", "steam games", "playstation", "psn", "xbox", "nintendo", "eshop", "epic games",
            "riot games", "blizzard", "roblox", "gamestop", "ticketmaster", "stubhub", "eventbrite",
            "live nation", "seatgeek", "six flags", "disneyland", "universal studios", "knott's",
            "sea world", "aquarium", "museum", "bowling", "karaoke", "ktv", "escape room", "dave & buster",
            "topgolf", "golf club", "casino", "影院", "电影院", "乐园", "密室", "剧院", "展览"
        ]),
        Rule(.groceries, [
            "costco", "sam's club", "sams club", "bj's wholesale", "bjs wholesale", "walmart", "wal-mart",
            "supercenter", "target", "super target", "amazon fresh", "amazon go", "instacart", "weee",
            "sayweee", "yamibuy", "亚米", "thrive market", "safeway", "vons", "albertsons", "pavilions",
            "ralphs", "kroger", "trader joe", "whole foods", "sprouts", "food 4 less", "foods co",
            "smart & final", "stater bros", "save mart", "lucky supermarket", "raley", "winco", "aldi",
            "publix", "wegmans", "h-e-b", "meijer", "giant eagle", "shoprite", "stop & shop",
            "harris teeter", "fred meyer", "king soopers", "grocery outlet", "food lion", "hy-vee",
            "erewhon", "gelson", "bristol farms", "nugget market", "berkeley bowl", "mollie stone",
            "99 ranch", "ranch 99", "ranch market", "tawa supermarket", "大华", "hmart", "h mart", "h-mart",
            "zion market", "galleria market", "seafood city", "island pacific", "hawaii supermarket",
            "夏威夷超市", "168 market", "great wall supermarket", "shun fat", "顺发", "順發", "sf supermarket",
            "sf market", "marina food", "kam man", "金门超市", "lotte plaza", "mitsuwa", "nijiya", "marukai",
            "tokyo central", "seiwa market", "t&t supermarket", "大统华", "百佳", "parknshop", "惠康", "new sang",
            "vien dong", "tak shing", "德昌", "asian market", "chinese supermarket", "中国超市", "华人超市", "亚洲超市",
            "韩国超市", "日本超市", "supermarket", "super market", "grocery", "groceries", "farmers market",
            "produce market", "food market", "mercado", "carniceria", "7-eleven", "7 eleven", "seven eleven",
            "超市", "菜市场", "早市", "粮油", "生鲜", "食品店"
        ]),
        Rule(.other, [
            "amazon", "amzn", "ebay", "etsy", "best buy", "apple store", "apple.com", "microcenter",
            "b&h photo", "newegg", "staples", "office depot", "fedex", "ups store", "usps", "post office",
            "bank of america", "wells fargo", "citibank", "venmo", "zelle", "paypal", "western union", "支付宝",
            "微信支付", "franchise tax board", "nordstrom", "macy", "tj maxx", "t.j. maxx", "marshalls",
            "ross dress", "old navy", "banana republic", "uniqlo", "h&m", "zara", "lululemon", "sephora",
            "ulta", "bath & body works", "nail salon", "hair salon", "barber", "dry clean", "laundromat",
            "理发", "美甲", "洗衣店", "干洗", "99 cents only", "dollar tree", "dollar general", "five below",
            "goodwill"
        ]),
        Rule(.dining, [
            "restaurant", "grill", "grille", "bar & grill", "bistro", "diner", "eatery", "tavern",
            "brasserie", "trattoria", "osteria", "taqueria", "cantina", "steakhouse", "buffet", "hot pot",
            "hotpot", "shabu", "kbbq", "korean bbq", "bbq", "sushi", "sashimi", "omakase", "izakaya",
            "yakitori", "ramen", "udon", "soba", "pho", "banh mi", "dim sum", "noodle house",
            "dumpling house", "teriyaki", "tonkatsu", "poke", "boba", "milk tea", "bubble tea", "tea house",
            "teahouse", "cafe", "café", "cafeteria", "coffee", "espresso", "bakery", "bake shop",
            "patisserie", "panaderia", "creamery", "gelato", "juice bar", "smoothie", "deli", "delicatessen",
            "food court", "canteen", "pub", "brewery", "brewhouse", "wine bar", "sports bar", "catering",
            "pizzeria", "pizza", "burger", "taco", "kitchen", "starbucks", "peet", "dunkin", "philz",
            "blue bottle", "tim hortons", "dutch bros", "caribou coffee", "85c", "85°c", "85度c",
            "paris baguette", "tous les jours", "jamba", "smoothie king", "cold stone", "baskin",
            "dairy queen", "krispy kreme", "cinnabon", "yogurtland", "pinkberry", "mcdonald", "burger king",
            "wendy", "in-n-out", "in n out", "shake shack", "five guys", "chick-fil-a", "chick fil a", "kfc",
            "popeyes", "taco bell", "chipotle", "subway", "panda express", "panera", "jack in the box",
            "carl's jr", "sonic drive", "arby", "whataburger", "raising cane", "wingstop", "del taco",
            "el pollo loco", "habit burger", "dave's hot chicken", "domino", "papa john", "pizza hut",
            "little caesar", "blaze pizza", "california pizza kitchen", "cheesecake factory", "olive garden",
            "applebee", "chili's", "denny", "ihop", "outback", "red lobster", "buffalo wild wings",
            "texas roadhouse", "yard house", "haidilao", "海底捞", "din tai fung", "鼎泰丰", "gyu-kaku", "牛角",
            "kura sushi", "藏寿司", "sushi gen", "sugarfish", "yoshinoya", "吉野家", "marugame", "丸龟", "ippudo",
            "一风堂", "boiling point", "gong cha", "kung fu tea", "chatime", "sharetea", "happy lemon",
            "tiger sugar", "yifang", "一芳", "coco fresh", "ten ren", "天仁", "teaspoon", "meet fresh", "鲜芋仙",
            "7 leaves", "sunright", "heytea", "喜茶", "奈雪", "餐厅", "饭店", "酒楼", "食府", "菜馆", "面馆", "小馆", "茶餐厅",
            "早茶", "小吃", "烧烤", "串串", "火锅", "川菜", "湘菜", "粤菜", "东北菜", "日料", "韩餐", "料理", "美食", "点心", "麻辣烫",
            "麻辣香锅", "米线", "咖啡", "奶茶", "甜品", "烘焙", "外卖"
        ])
    ]

    static let itemRules: [Rule] = [
        Rule(.transport, [
            "unleaded", "unlead", "regular unl", "premium unl", "supreme unl", "diesel", "gallons", "gallon",
            "gal @", "price/gal", "price per gal", "pump #", "fuel", "gasoline", "car wash", "oil change",
            "motor oil", "synthetic blend", "wiper blade", "tire rotation", "smog", "parking", "toll",
            // "机油" 是 "有机油麦菜" 的子串，中文只能用两字以上且不会互相嵌套的词。
            "fastrak", "metrocard", "汽油", "加油", "柴油", "洗车", "换机油", "机油更换", "轮胎",
            "停车费", "车费", "过路费", "机票", "车票"
        ]),
        Rule(.health, [
            "advil", "tylenol", "motrin", "ibuprofen", "acetaminophen", "aspirin", "claritin", "zyrtec",
            "benadryl", "pepto", "tums", "nyquil", "dayquil", "robitussin", "mucinex", "multivitamin",
            "supplement", "probiotic", "omega-3", "fish oil", "melatonin", "collagen", "band-aid", "bandage",
            "first aid", "prescription", "copay", "co-pay", "syringe", "thermometer", "kn95", "face mask",
            "covid test", "test kit", "contact lens", "eye drops", "insulin", "inhaler", "维生素", "钙片", "鱼油",
            "益生菌", "感冒药", "退烧", "止痛", "创可贴", "口罩", "处方", "挂号费", "诊费", "药品", "保健品"
        ]),
        Rule(.home, [
            "light bulb", "led bulb", "lightbulb", "battery", "batteries", "extension cord", "power strip",
            "screwdriver", "drill bit", "wrench", "hammer", "duct tape", "caulk", "primer", "plywood",
            "lumber", "2x4", "furnace filter", "air filter", "trash bag", "garbage bag", "storage bin",
            "hanger", "curtain", "comforter", "bed sheet", "bedsheet", "pillow case", "pillowcase",
            "mattress", "bath towel", "towel set", "doormat", "bookcase", "nightstand", "grill cover",
            "propane", "charcoal", "potting soil", "fertilizer", "灯泡", "电池", "垃圾袋", "收纳箱", "窗帘", "被子", "床单",
            "枕头", "家具", "地毯", "五金", "油漆"
        ]),
        Rule(.entertainment, [
            "admission", "movie ticket", "matinee", "concert", "arcade", "bowling lane", "green fee",
            "season pass", "门票", "入场券", "点播", "观影"
        ]),
        Rule(.dining, [
            "appetizer", "entree", "entrée", "a la carte", "side order", "daily special", "chef special",
            "house special", "soup of the day", "server", "gratuity", "auto grat", "service charge",
            "dine in", "dine-in", "takeout", "take-out", "corkage", "happy hour", "refill", "combo meal",
            "kids meal", "value meal", "套餐", "例汤", "前菜", "主菜", "加菜", "服务费", "茶位", "开台", "餐位", "外卖费", "打包费",
            "单点", "堂食",
            // 成品菜名。这一组必须留在 groceries 之前：否则 "牛肉面" 会先被
            // groceries 的 "牛肉" 吃掉，一碗面记成买菜。中文一律两字以上的成品菜，
            // 别加"面""饭"这种单字（会命中洗面奶、米饭）。
            "sashimi", "nigiri", "maki", "tempura", "teriyaki", "fried rice", "lo mein", "chow mein",
            "pad thai", "pho ", "banh mi", "burrito", "quesadilla", "gyro", "shawarma", "poke bowl",
            "牛肉面", "拉面", "炒饭", "盖饭", "拌饭", "煲仔饭", "炒面", "汤面", "小炒", "烤鸭", "锅贴",
            "生鱼片", "寿司卷", "刺身", "天妇罗", "乌冬", "拼盘", "例牌", "浓汤", "沙律"
        ]),
        Rule(.groceries, [
            "crv", "bag fee", "ca redemp", "milk", "eggs", "egg", "bread", "baguette", "croissant", "rice",
            "noodle", "pasta", "cheese", "yogurt", "butter", "cream", "tofu", "beef", "steak", "chuck",
            "pork", "loin", "ribs", "lamb", "brisket", "bacon", "chicken", "wings", "turkey", "salmon",
            "shrimp", "crab", "tuna", "tilapia", "seafood", "banana", "bananas", "blueberry", "blueberries",
            "strawberry", "grape", "mandarin", "watermelon", "peach", "mango", "pineapple", "avocado",
            "lemon", "apple", "broccoli", "cauliflower", "lettuce", "romaine", "spinach", "celery",
            "cabbage", "kale", "onion", "shallot", "shallots", "scallion", "cilantro", "garlic", "carrot",
            "potato", "tomato", "corn", "cucumber", "mushroom", "edamame", "salad", "produce", "organic",
            "frozen", "chips", "cereal", "oatmeal", "granola", "flour", "soy sauce", "vinegar", "olive oil",
            "sesame", "seasoning", "honey", "peanut butter", "broth", "tortilla", "dumpling", "wonton",
            "potsticker", "soda", "cola", "juice", "sparkling", "gatorade", "water", "wtr", "coffee bean",
            "tea bag", "green tea", "grn tea", "beer", "wine", "sake", "tissue", "paper towel",
            "toilet paper", "napkin", "detergent", "laundry", "dish soap", "sanitizer", "shampoo",
            "conditioner", "body wash", "lotion", "toothpaste", "toothbrush", "deodorant", "razor", "diaper",
            "wipes", "ziploc", "plastic wrap", "牛奶", "酸奶", "豆浆", "奶酪", "芝士", "黄油", "鸡蛋", "鸭蛋", "皮蛋", "面包",
            "吐司", "米饭", "大米", "面条", "拉面", "米粉", "河粉", "豆腐", "牛肉", "牛排", "猪肉", "五花", "羊肉", "培根", "火腿", "鸡肉",
            "三文鱼", "海鲜", "香蕉", "蓝莓", "草莓", "葡萄", "提子", "西瓜", "芒果", "菠萝", "牛油果", "柠檬", "苹果", "水果", "西兰花",
            "花椰菜", "生菜", "芹菜", "菠菜", "白菜", "青菜", "油菜", "韭菜", "香菜", "洋葱", "大蒜", "胡萝卜", "土豆", "番茄", "西红柿",
            "玉米", "黄瓜", "蘑菇", "香菇", "金针菇", "青椒", "辣椒", "豆角", "毛豆", "豌豆", "沙拉", "饺子", "水饺", "包子", "馄饨", "小笼包",
            "锅贴", "蛋糕", "饼干", "零食", "薯片", "方便面", "酱油", "食用油", "香油", "调料", "白糖", "食盐", "蜂蜜", "果酱", "罐头", "速冻",
            "有机", "纸巾", "抽纸", "卷纸", "厨房纸", "洗衣液", "洗发水", "沐浴露", "洗手液", "洗洁精", "牙膏", "牙刷", "纸尿裤", "湿巾", "保鲜膜"
        ])
    ]

    /// 餐馆小票的版式信号：这些词只印在堂食小票上，且不是商品行也不是金额行，
    /// 所以只能从原始 OCR 里捞。
    static let diningStructureSignals = [
        "server", "table #", "table:", "guests", "guest count", "covers",
        "gratuity", "auto grat", "dine in", "dine-in", "to go order",
        "check #", "order #", "服务员", "台号", "桌号", "堂食"
    ]

    /// 加油小票的版式信号。
    ///
    /// 注意：原始 OCR 文本**包含所有商品行**（`OCRRowComposer.composedRows` 逐行拼的
    /// 就是整张票），所以这里同样一个商品名里可能出现的词都不能放——把 "gallon"
    /// 挪到"只扫版式"那一侧是自欺欺人，"WHOLE MILK 1 GALLON" 照样在 OCR 里。
    /// 只留商品名里绝不会出现的写法。
    static let fuelStructureSignals = [
        "price/gal", "price per gal", "pump #", "fuel type", "加油", "汽油", "升数"
    ]

    /// 能安全拿去扫商品行的燃油证据：商品名里绝不会出现这些词。
    ///
    /// `gallon` / `diesel` 必须留在上面那张表里——前者是包装规格（"WHOLE MILK 1 GALLON"
    /// 是牛奶不是加油），后者是服装品牌（"DIESEL JEANS"）。拿版式词去扫商品行，
    /// 一张 Amazon Fresh 的菜票就会被判成交通。
    static let fuelItemSignals = [
        "unleaded", "unlead", "regular unl", "premium unl", "supreme unl",
        "gal @", "price/gal", "pump #", "汽油", "加油"
    ]

    // MARK: - 判定

    /// 三级本地判定，全落空返回 nil。`ocrTextLines` 传原始 OCR 行（手动录入没有就传空）。
    public static func localGuess(for receipt: ParsedReceipt, ocrTextLines: [String] = []) -> ReceiptCategoryGuess? {
        let merchant = normalizedMerchantName(receipt.merchantName)
        let itemHaystacks = receipt.items.map { normalizedText("\($0.name) \($0.sourceLine)") }
        let ocrHaystack = normalizedText(ocrTextLines.joined(separator: "\n"))

        if let category = merchantCategory(merchant: merchant, itemHaystacks: itemHaystacks) {
            return ReceiptCategoryGuess(category: category, source: .merchantRule)
        }
        if let category = structureCategory(ocrHaystack: ocrHaystack) {
            return ReceiptCategoryGuess(category: category, source: .structureSignal)
        }
        if let category = itemVoteCategory(receipt: receipt, itemHaystacks: itemHaystacks) {
            return ReceiptCategoryGuess(category: category, source: .itemVote)
        }
        return nil
    }

    /// 商家记忆的缓存键。"Costco Wholesale" / "COSTCO" / "Costco #1234 · 123 Main St"
    /// 必须收敛到同一个键，否则换个门店就要重新问一次模型。
    public static func merchantKey(_ merchantName: String) -> String {
        var text = normalizedMerchantName(merchantName)
        // 地址尾巴：从邮编或街道后缀开始整段丢掉。
        if let range = text.range(of: #"\b\d{5}(-\d{4})?\b"#, options: .regularExpression) {
            text = String(text[..<range.lowerBound])
        }
        // 街道后缀这一刀删掉了：它没锚定在门牌号上，"Main Street Cafe" 会被压成
        // "main"，"Dr Pepper Shop" 会被压成空。真地址里的门牌号是数字，下面那刀
        // （从第一个带数字的 token 起截断）本来就能把它连同街道名一起带走。
        // 法务后缀：让 "costco wholesale" 和 "costco" 变成同一个键。有语义的词
        //（market / supermarket / ranch）绝不能删。
        text = text.replacingOccurrences(
            of: #"\b(wholesale|inc|llc|ltd|corp|corporation|company|dba)\b"#,
            with: " ",
            options: .regularExpression
        )
        // 从第一个"不在开头的带数字 token"起整段砍掉：门店号（"SAFEWAY 1234"、
        // Target 的 "T-2871"、Chevron 的 "9-3821"）和残留的门牌号（"1234 Main"）
        // 都在这一刀里。
        // 两条保护：它必须不是第一个 token，且砍完还得剩下字母——否则 "7-Eleven"、
        // "99 Ranch"（数字在首位）和加油站的 "76"（数字是唯一 token）会被抹成空串。
        let tokens = text.split(separator: " ").map(String.init)
        if let cut = tokens.dropFirst().firstIndex(where: { $0.contains(where: \.isNumber) }) {
            let remaining = tokens[..<cut]
            if remaining.contains(where: { $0.contains(where: \.isLetter) }) {
                text = remaining.joined(separator: " ")
            }
        }
        let key = text.split(separator: " ").joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return key.isEmpty ? normalizedMerchantName(merchantName) : key
    }

    // MARK: - 各级实现

    private static func merchantCategory(merchant: String, itemHaystacks: [String]) -> ReceiptCategory? {
        guard !merchant.isEmpty else { return nil }
        guard let matched = firstMatch(in: merchant, rules: merchantRules) else { return nil }

        // 什么都卖的大卖场：只认两条商品级否决，别再加聪明规则。
        // Costco 加油站的小票商家名同样打 "COSTCO WHOLESALE"。
        if matched == .groceries {
            if itemHaystacks.contains(where: { containsAny(fuelItemSignals, in: $0) }) {
                return .transport
            }
            if itemHaystacks.contains(where: { containsAny(["prescription", "rx #", "copay", "处方"], in: $0) }) {
                return .health
            }
        }
        // 外卖平台也送超市：商品里凑出 3 个不同的生鲜词才改判。
        if matched == .dining, distinctMatchCount(itemHaystacks, category: .groceries) >= 3 {
            return .groceries
        }
        return matched
    }

    /// 只看原始 OCR。商品行里的证据交给下一级的加权投票——那里有"两个不同关键词
    /// 且占已匹配金额过半"的守卫，不会被单个词带偏。
    private static func structureCategory(ocrHaystack: String) -> ReceiptCategory? {
        if containsAny(fuelStructureSignals, in: ocrHaystack) { return .transport }
        if containsAny(diningStructureSignals, in: ocrHaystack) { return .dining }
        return nil
    }

    /// 按金额加权投票。要求冠军类目至少命中 2 个不同关键词、且占已匹配金额一半以上，
    /// 否则宁可返回 nil ——猜错的分类比没有分类更烦人。
    private static func itemVoteCategory(receipt: ParsedReceipt, itemHaystacks: [String]) -> ReceiptCategory? {
        var amountByCategory: [ReceiptCategory: Int] = [:]
        var keywordsByCategory: [ReceiptCategory: Set<String>] = [:]

        for (index, haystack) in itemHaystacks.enumerated() {
            guard let hit = firstMatchWithKeyword(in: haystack, rules: itemRules) else { continue }
            let amountMinor = max(1, receipt.items[index].amountMinor)
            amountByCategory[hit.category, default: 0] += amountMinor
            keywordsByCategory[hit.category, default: []].insert(hit.keyword)
        }

        let matchedAmount = amountByCategory.values.reduce(0, +)
        guard matchedAmount > 0 else { return nil }
        guard let winner = amountByCategory.max(by: { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return declarationOrder(lhs.key) > declarationOrder(rhs.key)
        }) else { return nil }

        guard (keywordsByCategory[winner.key]?.count ?? 0) >= 2 else { return nil }
        guard winner.value * 2 >= matchedAmount else { return nil }
        return winner.key
    }

    /// 金额打平时按枚举声明顺序取靠前的那个，保证结果稳定可测。
    private static func declarationOrder(_ category: ReceiptCategory) -> Int {
        ReceiptCategory.allCases.firstIndex(of: category) ?? ReceiptCategory.allCases.count
    }

    // MARK: - 匹配原语

    private static func firstMatch(in haystack: String, rules: [Rule]) -> ReceiptCategory? {
        firstMatchWithKeyword(in: haystack, rules: rules)?.category
    }

    private static func firstMatchWithKeyword(
        in haystack: String,
        rules: [Rule]
    ) -> (category: ReceiptCategory, keyword: String)? {
        for rule in rules {
            for keyword in rule.keywords where matches(keyword, in: haystack) {
                return (rule.category, keyword)
            }
        }
        return nil
    }

    private static func containsAny(_ keywords: [String], in haystack: String) -> Bool {
        keywords.contains { matches($0, in: haystack) }
    }

    private static func distinctMatchCount(_ haystacks: [String], category: ReceiptCategory) -> Int {
        let keywords = itemRules.filter { $0.category == category }.flatMap(\.keywords)
        var hits: Set<String> = []
        for haystack in haystacks {
            for keyword in keywords where matches(keyword, in: haystack) {
                hits.insert(keyword)
            }
        }
        return hits.count
    }

    /// 中文子串匹配，英文整词匹配。整词那条边界正则是防 "CHUCK STEAK" 命中 "tea"
    /// 这类误伤的唯一防线，别为了图快换成 contains。
    private static func matches(_ keyword: String, in haystack: String) -> Bool {
        guard !keyword.isEmpty, !haystack.isEmpty else { return false }
        if keyword.contains(where: { $0.unicodeScalars.contains { $0.value > 0x2FFF } }) {
            return haystack.contains(keyword)
        }
        // 边界只加在关键词本身以字母数字收尾的那一侧。"pump #" 后面跟的必然是数字，
        // 硬套尾部边界会让它永远匹配不上 "PUMP # 6"；"price/gal" 同理。
        let escaped = NSRegularExpression.escapedPattern(for: keyword)
        let needsLeadingBoundary = keyword.first.map { $0.isLetter || $0.isNumber } ?? false
        let needsTrailingBoundary = keyword.last.map { $0.isLetter || $0.isNumber } ?? false
        let pattern = (needsLeadingBoundary ? #"(^|[^a-z0-9])"# : "")
            + escaped
            + (needsTrailingBoundary ? #"([^a-z0-9]|$)"# : "")
        return haystack.range(of: pattern, options: .regularExpression) != nil
    }

    private static func normalizedMerchantName(_ text: String) -> String {
        var normalized = normalizedText(text)
        normalized = normalized.replacingOccurrences(of: #"#\s*\d+"#, with: " ", options: .regularExpression)
        normalized = normalized.replacingOccurrences(
            of: #"\b(store|no|nbr)\.?\s*#?\s*\d+\b"#,
            with: " ",
            options: .regularExpression
        )
        return normalized.split(separator: " ").joined(separator: " ")
    }

    /// 小写、去变音符、全角转半角，弯引号归一成 ASCII 撇号
    ///（"trader joe’s" 和 "trader joe's" 必须是同一个串）。
    private static func normalizedText(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{FF03}", with: "#")
    }
}
