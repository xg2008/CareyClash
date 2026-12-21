package com.careyclash.android.core

object NodeScorer {
    private val infoKeywords = listOf(
        "剩余流量", "套餐到期", "过期时间", "距离下次", "流量重置",
        "官网", "最新地址", "公告", "群组", "频道", "客服", "续费",
        "expire", "traffic", "reset", "remaining", "website", "notice", "support"
    )

    fun isInfoNode(name: String): Boolean {
        val lower = name.trim().lowercase()
        if (lower.isEmpty()) return true
        if (lower == "direct" || lower == "reject") return false
        return infoKeywords.any { lower.contains(it) }
    }

    fun isUsNode(name: String): Boolean {
        val u = name.uppercase()
        return name.contains("美国") || u.contains("US") || u.contains("USA") ||
            u.contains("UNITED STATES") || name.contains("🇺🇸") ||
            u.contains("LOS ANGELES") || u.contains("SAN JOSE") || u.contains("SILICON")
    }

    fun isSingaporeNode(name: String): Boolean {
        val u = name.uppercase()
        return name.contains("新加坡") || name.contains("狮城") ||
            u.contains("SG") || u.contains("SGP") || u.contains("SINGAPORE") || name.contains("🇸🇬")
    }

    fun isJapanNode(name: String): Boolean {
        val u = name.uppercase()
        return name.contains("日本") || name.contains("东京") || name.contains("大阪") ||
            u.contains("JP") || u.contains("JAPAN") || u.contains("TOKYO") || name.contains("🇯🇵")
    }

    fun isTaiwanNode(name: String): Boolean {
        val u = name.uppercase()
        return name.contains("台湾") || name.contains("台灣") || name.contains("台北") ||
            u.contains("TW") || u.contains("TAIWAN") || name.contains("🇹🇼")
    }

    fun isHongKongNode(name: String): Boolean {
        val u = name.uppercase()
        return name.contains("香港") || u.contains("HK") || u.contains("HONG KONG") || name.contains("🇭🇰")
    }

    fun regionFlag(name: String): String = when {
        isUsNode(name) -> "🇺🇸"
        isSingaporeNode(name) -> "🇸🇬"
        isJapanNode(name) -> "🇯🇵"
        isTaiwanNode(name) -> "🇹🇼"
        isHongKongNode(name) -> "🇭🇰"
        name.contains("韩国") || name.uppercase().contains("KR") || name.contains("🇰🇷") -> "🇰🇷"
        name.contains("英国") || name.uppercase().contains("UK") || name.contains("🇬🇧") -> "🇬🇧"
        name.contains("德国") || name.uppercase().contains("DE") || name.contains("🇩🇪") -> "🇩🇪"
        name.equals("DIRECT", ignoreCase = true) -> "🏠"
        else -> "🌐"
    }

    fun aiOrderRank(name: String): Int = when {
        isUsNode(name) -> 0
        isSingaporeNode(name) -> 1
        isJapanNode(name) -> 2
        isTaiwanNode(name) -> 3
        else -> 4
    }
}
