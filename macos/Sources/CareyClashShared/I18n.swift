import Foundation

public struct LanguageOption: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let nativeName: String
    public let chineseName: String

    public init(_ code: String, _ nativeName: String, _ chineseName: String) {
        self.code = code
        self.nativeName = nativeName
        self.chineseName = chineseName
    }
}

public enum I18n {
    public static let allLanguages: [LanguageOption] = [
        LanguageOption("zh-CN", "简体中文", "简体中文"),
        LanguageOption("zh-TW", "繁體中文", "繁体中文"),
        LanguageOption("en-US", "English", "English"),
        LanguageOption("ja-JP", "日本語", "日语"),
        LanguageOption("ko-KR", "한국어", "韩语"),
        LanguageOption("fr-FR", "Français", "法语"),
        LanguageOption("de-DE", "Deutsch", "德语"),
        LanguageOption("es-ES", "Español", "西班牙语"),
        LanguageOption("pt-BR", "Português", "葡萄牙语"),
        LanguageOption("ru-RU", "Русский", "俄语"),
        LanguageOption("ar-SA", "العربية", "阿拉伯语"),
        LanguageOption("hi-IN", "हिन्दी", "印地语"),
        LanguageOption("it-IT", "Italiano", "意大利语"),
        LanguageOption("nl-NL", "Nederlands", "荷兰语"),
        LanguageOption("pl-PL", "Polski", "波兰语"),
        LanguageOption("tr-TR", "Türkçe", "土耳其语"),
        LanguageOption("vi-VN", "Tiếng Việt", "越南语"),
        LanguageOption("th-TH", "ไทย", "泰语"),
        LanguageOption("id-ID", "Bahasa Indonesia", "印尼语"),
        LanguageOption("ms-MY", "Bahasa Melayu", "马来语"),
        LanguageOption("sv-SE", "Svenska", "瑞典语"),
        LanguageOption("nb-NO", "Norsk", "挪威语"),
        LanguageOption("da-DK", "Dansk", "丹麦语"),
        LanguageOption("fi-FI", "Suomi", "芬兰语"),
        LanguageOption("cs-CZ", "Čeština", "捷克语"),
        LanguageOption("el-GR", "Ελληνικά", "希腊语"),
        LanguageOption("he-IL", "עברית", "希伯来语"),
        LanguageOption("uk-UA", "Українська", "乌克兰语"),
        LanguageOption("ro-RO", "Română", "罗马尼亚语"),
        LanguageOption("hu-HU", "Magyar", "匈牙利语"),
        LanguageOption("fil-PH", "Filipino", "菲律宾语"),
        LanguageOption("bn-BD", "বাংলা", "孟加拉语")
    ]

    private static let dict: [String: [String: String]] = [
        "zh-CN": [
            "tab_home": "首页", "tab_nodes": "节点", "tab_audit": "质检", "tab_settings": "设置",
            "card_stats": "统计", "card_rules": "规则", "card_proxy": "代理", "card_rules_sub": "可视化分流",
            "connected": "已连接", "disconnected": "未连接", "connecting": "连接中...",
            "mode_rule": "规则", "mode_global": "全局", "mode_direct": "直连",
            "btn_swap": "更换", "btn_test_all": "全部测速", "btn_add_sub": "增加订阅"
        ],
        "zh-TW": [
            "tab_home": "首頁", "tab_nodes": "節點", "tab_audit": "質檢", "tab_settings": "設定",
            "card_stats": "統計", "card_rules": "規則", "card_proxy": "代理", "card_rules_sub": "視覺化分流",
            "connected": "已連線", "disconnected": "未連線", "connecting": "連線中...",
            "mode_rule": "規則", "mode_global": "全局", "mode_direct": "直連",
            "btn_swap": "更換", "btn_test_all": "全部測速", "btn_add_sub": "新增訂閱"
        ],
        "en-US": [
            "tab_home": "Home", "tab_nodes": "Nodes", "tab_audit": "Audit", "tab_settings": "Settings",
            "card_stats": "Stats", "card_rules": "Rules", "card_proxy": "Proxy", "card_rules_sub": "Visual Rules",
            "connected": "Connected", "disconnected": "Disconnected", "connecting": "Connecting...",
            "mode_rule": "Rule", "mode_global": "Global", "mode_direct": "Direct",
            "btn_swap": "Swap", "btn_test_all": "Test All", "btn_add_sub": "Add Sub"
        ],
        "ja-JP": [
            "tab_home": "ホーム", "tab_nodes": "ノード", "tab_audit": "診断", "tab_settings": "設定",
            "card_stats": "統計", "card_rules": "ルール", "card_proxy": "プロキシ", "card_rules_sub": "ルール管理",
            "connected": "接続済み", "disconnected": "未接続", "connecting": "接続中...",
            "mode_rule": "ルール", "mode_global": "グローバル", "mode_direct": "直接接続",
            "btn_swap": "切替", "btn_test_all": "速度計測", "btn_add_sub": "購読追加"
        ],
        "ko-KR": [
            "tab_home": "홈", "tab_nodes": "노드", "tab_audit": "진단", "tab_settings": "설정",
            "card_stats": "통계", "card_rules": "규칙", "card_proxy": "프록시", "card_rules_sub": "규칙 관리",
            "connected": "연결됨", "disconnected": "미연결", "connecting": "연결 중...",
            "mode_rule": "규칙", "mode_global": "글로벌", "mode_direct": "직접",
            "btn_swap": "변경", "btn_test_all": "속도 테스트", "btn_add_sub": "구독 추가"
        ]
    ]

    public static func getDisplayName(_ code: String) -> String {
        for l in allLanguages where l.code.caseInsensitiveCompare(code) == .orderedSame {
            return l.nativeName
        }
        return "简体中文"
    }

    public static func t(_ lang: String, _ key: String, fallbackZh: String) -> String {
        let eff = lang.isEmpty ? "zh-CN" : lang
        if let map = dict[eff], let v = map[key] { return v }
        if !eff.lowercased().hasPrefix("zh"), let en = dict["en-US"]?[key] { return en }
        return fallbackZh
    }
}
