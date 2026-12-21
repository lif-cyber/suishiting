import Foundation

/// 常见包名 -> 中文名。没收录的自己手动改名即可（会本地记住）
enum AppNameMap {

    static func name(for package: String) -> String? {
        if let hit = table[package] { return hit }
        // 部分应用的包名带后缀（如 .lite / .pad），做一次前缀匹配
        for (key, value) in table where package.hasPrefix(key + ".") {
            return value
        }
        return nil
    }

    static let table: [String: String] = [
        // 腾讯系
        "com.tencent.mm": "微信",
        "com.tencent.mobileqq": "QQ",
        "com.tencent.tim": "TIM",
        "com.tencent.wework": "企业微信",
        "com.tencent.mtt": "QQ浏览器",
        "com.tencent.qqlive": "腾讯视频",
        "com.tencent.qqmusic": "QQ音乐",
        "com.tencent.karaoke": "全民K歌",
        "com.tencent.weread": "微信读书",
        "com.tencent.android.qqdownloader": "应用宝",
        "com.tencent.news": "腾讯新闻",
        "com.tencent.qqmail": "QQ邮箱",
        "com.tencent.tmgp.sgame": "王者荣耀",
        "com.tencent.tmgp.pubgmhd": "和平精英",
        "com.tencent.jkchess": "金铲铲之战",
        "com.tencent.lolm": "英雄联盟手游",
        "com.tencent.qqpimsecure": "腾讯手机管家",

        // 字节系
        "com.ss.android.ugc.aweme": "抖音",
        "com.ss.android.ugc.live": "抖音火山版",
        "com.ss.android.article.news": "今日头条",
        "com.ss.android.article.video": "西瓜视频",
        "com.ss.android.lark": "飞书",
        "com.phoenix.read": "番茄小说",
        "com.dragon.read": "番茄免费小说",
        "com.larus.nova": "豆包",
        "com.zhiliaoapp.musically": "TikTok",
        "com.ss.android.ugc.trill": "TikTok",

        // 阿里系
        "com.eg.android.AlipayGphone": "支付宝",
        "com.taobao.taobao": "淘宝",
        "com.tmall.wireless": "天猫",
        "com.taobao.idlefish": "闲鱼",
        "com.taobao.litetao": "淘特",
        "com.alibaba.android.rimet": "钉钉",
        "com.alibaba.wireless": "阿里巴巴",
        "com.aliyun.tongyi": "通义",
        "com.autonavi.minimap": "高德地图",
        "com.taobao.trip": "飞猪",
        "com.youku.phone": "优酷",
        "com.taobao.qianniu": "千牛",
        "com.wudaokou.hippo": "盒马",
        "com.UCMobile": "UC浏览器",
        "com.quark.browser": "夸克",

        // 电商 / 生活
        "com.xunmeng.pinduoduo": "拼多多",
        "com.jingdong.app.mall": "京东",
        "com.jd.jdlite": "京喜",
        "com.sankuai.meituan": "美团",
        "com.sankuai.meituan.takeoutnew": "美团外卖",
        "com.dianping.v1": "大众点评",
        "me.ele": "饿了么",
        "com.sdu.didi.psnger": "滴滴出行",
        "com.MobileTicket": "铁路12306",
        "ctrip.android.view": "携程旅行",
        "com.Qunar": "去哪儿旅行",
        "com.unionpay": "云闪付",

        // 内容 / 社交
        "com.sina.weibo": "微博",
        "tv.danmaku.bili": "哔哩哔哩",
        "com.xingin.xhs": "小红书",
        "com.smile.gifmaker": "快手",
        "com.kuaishou.nebula": "快手极速版",
        "com.zhihu.android": "知乎",
        "com.douban.frodo": "豆瓣",
        "com.netease.cloudmusic": "网易云音乐",
        "com.netease.newsreader.activity": "网易新闻",
        "com.immomo.momo": "陌陌",
        "com.gotokeep.keep": "Keep",
        "com.youdao.dict": "网易有道词典",
        "com.youdao.note": "有道云笔记",
        "com.evernote": "印象笔记",

        // 工具 / 系统
        "com.baidu.BaiduMap": "百度地图",
        "com.baidu.searchbox": "百度",
        "com.baidu.netdisk": "百度网盘",
        "com.lemon.lv": "剪映",
        "com.coolapk.market": "酷安",
        "com.termux": "Termux",
        "com.estrongs.android.pop": "ES文件浏览器",
        "com.android.settings": "设置",
        "com.android.vending": "Google Play",
        "com.android.calculator2": "计算器",
        "com.android.deskclock": "时钟",
        "com.android.calendar": "日历",
        "com.android.contacts": "联系人",
        "com.android.dialer": "电话",
        "com.android.mms": "信息",
        "com.android.camera": "相机",
        "com.android.gallery3d": "相册",

        // 海外
        "com.google.android.youtube": "YouTube",
        "com.android.chrome": "Chrome",
        "com.whatsapp": "WhatsApp",
        "com.instagram.android": "Instagram",
        "com.facebook.katana": "Facebook",
        "org.telegram.messenger": "Telegram",
        "com.spotify.music": "Spotify",
        "com.twitter.android": "X",
        "com.openai.chatgpt": "ChatGPT",
        "com.anthropic.claude": "Claude",
        "com.deepseek.chat": "DeepSeek",

        // 银行
        "com.icbc": "工商银行",
        "com.chinamworld.main": "建设银行",
        "com.android.bankabc": "农业银行",
        "com.chinamworld.bocmbci": "中国银行",
        "com.cmbchina.ccd.pluto.cmbActivity": "招商银行"
    ]
}
