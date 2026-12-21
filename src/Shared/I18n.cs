using System;
using System.Collections.Generic;

namespace CareyClash.Shared
{
    public class LanguageOption
    {
        public string Code { get; set; }
        public string NativeName { get; set; }
        public string ChineseName { get; set; }

        public LanguageOption(string code, string nativeName, string chineseName)
        {
            Code = code;
            NativeName = nativeName;
            ChineseName = chineseName;
        }
    }

    public static class I18n
    {
        public static readonly LanguageOption[] AllLanguages = new[]
        {
            new LanguageOption("zh-CN", "简体中文", "简体中文"),
            new LanguageOption("zh-TW", "繁體中文", "繁体中文"),
            new LanguageOption("en-US", "English", "English (Default)"),
            new LanguageOption("ja-JP", "日本語", "日语"),
            new LanguageOption("ko-KR", "한국어", "韩语"),
            new LanguageOption("fr-FR", "Français", "法语"),
            new LanguageOption("de-DE", "Deutsch", "德语"),
            new LanguageOption("es-ES", "Español", "西班牙语"),
            new LanguageOption("pt-BR", "Português", "葡萄牙语"),
            new LanguageOption("ru-RU", "Русский", "俄语"),
            new LanguageOption("ar-SA", "العربية", "阿拉伯语"),
            new LanguageOption("hi-IN", "हिन्दी", "印地语"),
            new LanguageOption("it-IT", "Italiano", "意大利语"),
            new LanguageOption("nl-NL", "Nederlands", "荷兰语"),
            new LanguageOption("pl-PL", "Polski", "波兰语"),
            new LanguageOption("tr-TR", "Türkçe", "土耳其语"),
            new LanguageOption("vi-VN", "Tiếng Việt", "越南语"),
            new LanguageOption("th-TH", "ไทย", "泰语"),
            new LanguageOption("id-ID", "Bahasa Indonesia", "印尼语"),
            new LanguageOption("ms-MY", "Bahasa Melayu", "马来语"),
            new LanguageOption("sv-SE", "Svenska", "瑞典语"),
            new LanguageOption("nb-NO", "Norsk", "挪威语"),
            new LanguageOption("da-DK", "Dansk", "丹麦语"),
            new LanguageOption("fi-FI", "Suomi", "芬兰语"),
            new LanguageOption("cs-CZ", "Čeština", "捷克语"),
            new LanguageOption("el-GR", "Ελληνικά", "希腊语"),
            new LanguageOption("he-IL", "עברית", "希伯来语"),
            new LanguageOption("uk-UA", "Українська", "乌克兰语"),
            new LanguageOption("ro-RO", "Română", "罗马尼亚语"),
            new LanguageOption("hu-HU", "Magyar", "匈牙利语"),
            new LanguageOption("fil-PH", "Filipino", "菲律宾语"),
            new LanguageOption("bn-BD", "বাংলা", "孟加拉语")
        };

        private static readonly Dictionary<string, Dictionary<string, string>> Dict = BuildDict();

        private static Dictionary<string, Dictionary<string, string>> BuildDict()
        {
            var d = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);

            d["zh-CN"] = new Dictionary<string, string>
            {
                { "tab_home", "首页" }, { "tab_nodes", "节点" }, { "tab_audit", "质检" }, { "tab_settings", "设置" },
                { "card_stats", "统计" }, { "card_rules", "规则" }, { "card_proxy", "代理" },
                { "connected", "已连接" }, { "disconnected", "未连接" }, { "connecting", "连接中..." },
                { "mode_rule", "规则" }, { "mode_global", "全局" }, { "mode_direct", "直连" },
                { "btn_swap", "更换" }, { "btn_test_all", "全部测速" }
            };
            d["zh-TW"] = new Dictionary<string, string>
            {
                { "tab_home", "首頁" }, { "tab_nodes", "節點" }, { "tab_audit", "質檢" }, { "tab_settings", "設定" },
                { "card_stats", "統計" }, { "card_rules", "規則" }, { "card_proxy", "代理" },
                { "connected", "已連線" }, { "disconnected", "未連線" }, { "connecting", "連線中..." },
                { "mode_rule", "規則" }, { "mode_global", "全局" }, { "mode_direct", "直連" },
                { "btn_swap", "更換" }, { "btn_test_all", "全部測速" }
            };
            d["en-US"] = new Dictionary<string, string>
            {
                { "tab_home", "Home" }, { "tab_nodes", "Nodes" }, { "tab_audit", "Audit" }, { "tab_settings", "Settings" },
                { "card_stats", "Stats" }, { "card_rules", "Rules" }, { "card_proxy", "Proxy" },
                { "connected", "Connected" }, { "disconnected", "Disconnected" }, { "connecting", "Connecting..." },
                { "mode_rule", "Rule" }, { "mode_global", "Global" }, { "mode_direct", "Direct" },
                { "btn_swap", "Swap" }, { "btn_test_all", "Test All" }
            };
            d["ja-JP"] = new Dictionary<string, string>
            {
                { "tab_home", "ホーム" }, { "tab_nodes", "ノード" }, { "tab_audit", "診断" }, { "tab_settings", "設定" },
                { "card_stats", "統計" }, { "card_rules", "ルール" }, { "card_proxy", "プロキシ" },
                { "connected", "接続済み" }, { "disconnected", "未接続" }, { "connecting", "接続中..." },
                { "mode_rule", "ルール" }, { "mode_global", "グローバル" }, { "mode_direct", "直接接続" },
                { "btn_swap", "切替" }, { "btn_test_all", "速度計測" }
            };
            d["ko-KR"] = new Dictionary<string, string>
            {
                { "tab_home", "홈" }, { "tab_nodes", "노드" }, { "tab_audit", "진단" }, { "tab_settings", "설정" },
                { "card_stats", "통계" }, { "card_rules", "규칙" }, { "card_proxy", "프록시" },
                { "connected", "연결됨" }, { "disconnected", "미연결" }, { "connecting", "연결 중..." },
                { "mode_rule", "규칙" }, { "mode_global", "글로벌" }, { "mode_direct", "직접" },
                { "btn_swap", "변경" }, { "btn_test_all", "속도 테스트" }
            };
            return d;
        }

        public static string GetDisplayName(string code)
        {
            foreach (var l in AllLanguages)
            {
                if (string.Equals(l.Code, code, StringComparison.OrdinalIgnoreCase)) return l.NativeName;
            }
            return "简体中文";
        }

        public static string T(string lang, string key, string fallbackZh)
        {
            if (string.IsNullOrEmpty(lang)) lang = "en-US";
            Dictionary<string, string> map;
            if (Dict.TryGetValue(lang, out map) && map.ContainsKey(key)) return map[key];
            if (!lang.StartsWith("zh", StringComparison.OrdinalIgnoreCase) && Dict["en-US"].ContainsKey(key))
            {
                return Dict["en-US"][key];
            }
            return fallbackZh;
        }
    }
}
