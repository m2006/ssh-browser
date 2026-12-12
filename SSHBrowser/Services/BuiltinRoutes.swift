import Foundation

/// 内置分流预设：常见国内站点直连，其余默认走 SSH。
///
/// 只做域名后缀匹配（`qq.com` 也匹配 `www.qq.com`）。
/// 用户手动规则排在预设之前，可以随时覆盖这里的判断。
enum BuiltinRoutes {
    static let directDomains: [String] = [
        // 搜索 / 门户 / 资讯
        "baidu.com", "bdstatic.com", "hao123.com",
        "qq.com", "qpic.cn", "gtimg.com", "tencent.com", "weixin.com",
        "sina.com.cn", "sina.cn", "sinaimg.cn", "weibo.com", "weibo.cn",
        "sohu.com", "ifeng.com", "163.com", "126.net", "127.net", "netease.com",
        "people.com.cn", "xinhuanet.com", "chinadaily.com.cn", "cctv.com", "cntv.cn", "cnr.cn",
        "toutiao.com", "bytedance.com", "douyin.com", "ixigua.com", "feishu.cn", "larkoffice.com",
        "zhihu.com", "zhimg.com", "douban.com", "doubanio.com", "jianshu.com", "csdn.net", "cnblogs.com",
        "36kr.com", "huxiu.com", "sspai.com", "ithome.com", "cnbeta.com", "oschina.net", "gitee.com",

        // 视频 / 音乐 / 直播
        "bilibili.com", "biliapi.com", "biliapi.net", "hdslb.com", "bilivideo.com", "b23.tv",
        "iqiyi.com", "qiyi.com", "youku.com", "tudou.com", "mgtv.com", "hunantv.com",
        "kuaishou.com", "gifshow.com", "huya.com", "douyu.com", "yy.com",
        "music.163.com", "y.qq.com", "kugou.com", "kuwo.cn", "xiami.com",

        // 电商 / 生活
        "taobao.com", "tmall.com", "alicdn.com", "alipay.com", "alibaba.com", "1688.com", "aliyun.com", "aliyuncs.com",
        "jd.com", "360buyimg.com", "jd.hk",
        "pinduoduo.com", "yangkeduo.com", "suning.com", "vip.com", "mogujie.com",
        "meituan.com", "dianping.com", "ele.me", "ctrip.com", "qunar.com", "ly.com", "fliggy.com",
        "58.com", "ganji.com", "ke.com", "lianjia.com", "anjuke.com", "fang.com",
        "xiaohongshu.com", "xhscdn.com", "dewu.com",
        "12306.cn", "amap.com", "autohome.com.cn", "bitauto.com", "dongchedi.com",

        // 工具 / 云服务 / 手机厂商
        "w3school.com.cn", "bootcdn.net", "staticfile.org", "bootcss.com",
        "myqcloud.com", "qcloud.com", "tencentcloud.com", "huaweicloud.com", "hicloud.com",
        "huawei.com", "xiaomi.com", "mi.com", "miui.com", "oppo.com", "vivo.com", "realme.com", "meizu.com",
        "lenovo.com.cn", "thinkpad.com.cn", "zte.com.cn", "honor.com",

        // 银行 / 政务 / 教育
        "icbc.com.cn", "ccb.com", "abchina.com", "boc.cn", "bankofchina.com", "cmbchina.com",
        "bankcomm.com", "psbc.com", "cebbank.com", "citicbank.com", "spdb.com.cn",
        "gov.cn", "edu.cn", "miit.gov.cn", "12345.gov.cn",

        // 运营商
        "10086.cn", "189.cn", "10010.com", "chinaunicom.com", "chinatelecom.com.cn"
    ]

    static var count: Int { directDomains.count }

    static let rules: [SmartRouteRule] =
        directDomains.map { SmartRouteRule(pattern: $0, action: .direct) }
}
