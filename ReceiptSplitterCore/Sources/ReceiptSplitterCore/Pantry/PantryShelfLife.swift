import Foundation

/// 生鲜放冰箱里大概能活几天。
///
/// **为什么需要它**：原来推断吃完日期只有一个来源——平均复购间隔，而那需要
/// 至少买过两次。刚开始用的时候每样东西都只买过一两次，等于推断从没生效过，
/// 每一批都得手动拖。冷启动阶段恰恰是决定用不用得下去的阶段。
///
/// **而且复购间隔本来就不等于保质期。** 菠菜 40 天才买一次，不代表那把菠菜
/// 活了 40 天——它早烂了。快消品两者重合，低频商品完全是两回事。
/// 所以终点该取 `min(复购间隔, 保质期)`：要么你又买了，要么它坏了，谁先到算谁。
///
/// 这里的天数是冷藏条件下的常识值，不追求精确——它只是个起点，
/// 用户拖一下就以他说的为准，攒够历史之后复购间隔也会接管。
public enum PantryShelfLife {
    /// 关键词 → 冷藏天数。**顺序有意义**：先匹配到的先算，
    /// 所以具体的（`三文鱼`）要排在笼统的（`鱼`）前面。
    private static let table: [(keywords: [String], days: Int)] = [
        // 海鲜最不经放
        (["salmon", "shrimp", "crab", "tuna", "tilapia", "seafood", "fish",
          "三文鱼", "虾", "蟹", "鱼", "海鲜"], 2),
        // 生肉
        (["beef", "steak", "chuck", "shank", "pork", "loin", "ribs", "lamb",
          "brisket", "chicken", "chkn", "wings", "turkey", "meat", "sausage",
          "牛肉", "牛排", "牛腱", "猪肉", "五花", "里脊", "羊肉", "鸡肉", "鸡胸", "鸭", "肉"], 3),
        // 叶菜
        (["lettuce", "romaine", "spinach", "cilantro", "kale", "herb", "salad", "sprout",
          "生菜", "菠菜", "香菜", "韭菜", "油菜", "青菜", "沙拉", "芽"], 5),
        // 熟食、豆制品、面包、浆果、香蕉
        (["deli", "tofu", "bread", "baguette", "croissant", "berry", "berries",
          "strawberry", "blueberry", "banana",
          "熟食", "豆腐", "豆制品", "面包", "吐司", "草莓", "蓝莓", "香蕉"], 5),
        // 大部分蔬菜和水果
        (["broccoli", "cauliflower", "cucumber", "tomato", "mushroom", "celery",
          "scallion", "avocado", "peach", "mango", "grape", "produce",
          "西兰花", "花椰菜", "黄瓜", "番茄", "西红柿", "蘑菇", "香菇", "金针菇",
          "芹菜", "葱", "牛油果", "桃", "芒果", "葡萄", "提子"], 7),
        (["milk", "牛奶", "豆浆"], 7),
        (["cabbage", "carrot", "onion", "白菜", "胡萝卜", "洋葱"], 14),
        (["yogurt", "cream", "butter", "酸奶", "黄油", "奶油"], 14),
        (["apple", "orange", "lemon", "mandarin", "cheese",
          "苹果", "橙", "柠檬", "柑", "奶酪", "芝士"], 21),
        (["egg", "鸡蛋", "鸭蛋"], 28),
    ]

    /// 兜底：能判定为生鲜、但没命中具体条目的。
    private static let fallbackDays = 7

    /// 这个商品大概能放几天。不是生鲜就返回 nil。
    public static func days(name: String, sourceLine: String?) -> Int? {
        guard PantryPerishability.isPerishable(name: name, sourceLine: sourceLine) else { return nil }
        let haystack = ((sourceLine ?? "") + " " + name).lowercased()
        for entry in table where entry.keywords.contains(where: { haystack.contains($0) }) {
            return entry.days
        }
        return fallbackDays
    }
}
