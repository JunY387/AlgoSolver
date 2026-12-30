import Foundation

/// The rules for a conversation held in Chinese. The recognizer often leaves out the question mark, so what the words say decides.
enum Mandarin {
    private static func isHan(_ c:Unicode.Scalar) -> Bool { (0x4E00...0x9FFF).contains(c.value) || (0x3400...0x4DBF).contains(c.value) }
    static func han(_ text:String) -> Int { text.unicodeScalars.reduce(0) { $0 + (isHan($1) ? 1 : 0) } }
    /// Chinese with names such as React in it is Chinese. English that quotes one Chinese word is not.
    static func spoken(_ text:String) -> Bool {
        let count = han(text)
        guard count > 0 else { return false }
        return count >= text.split(whereSeparator:{ !($0.isASCII && $0.isLetter) }).count
    }
    /// The recognizer writes "你好 ，听得到吗 ？". Between Chinese words and marks there is no space.
    static func tidy(_ text:String) -> String {
        replacing(#"(?<=\p{Han}) +(?=\p{Han})"#,in:replacing(#" *([，。！？；：、]) *"#,in:text,with:"$1"),with:"")
    }
    /// About as many English words as this takes to say.
    static func length(_ text:String) -> Int { (han(text) * 2 + 2) / 3 + text.split(whereSeparator:{ !($0.isASCII && ($0.isLetter || $0.isNumber)) }).count }

    /// The digits, with 30万 read as 300,000. 一 and 两 are ordinary words here, although Swift counts them as numbers.
    static func numbers(_ text:String) -> Set<String> {
        var plain = text
        for (unit,size) in [("万",10_000.0),("亿",100_000_000.0)] {
            while let range = plain.range(of:#"\d[\d,]*(?:\.\d+)? *"# + unit,options:.regularExpression),
                  let value = Double(plain[range].filter { $0.isASCII && ($0.isNumber || $0 == ".") }) {
                plain.replaceSubrange(range,with:(value * size).formatted(.number.locale(Locale(identifier:"en_US"))) + " ")
            }
        }
        var found = Set(plain.split(whereSeparator:{ !($0.isASCII && $0.isNumber) }).map(String.init))
        for match in text.matches(of:#/(百分之)?([零一二两三四五六七八九十百千万亿]+)/#) {
            // 百分之五 and 三十万 are figures. 一个, 千万 and 万一 are not.
            guard match.output.1 != nil || match.output.2.count > 1, let value = value(match.output.2) else { continue }
            found.formUnion(value.formatted(.number.locale(Locale(identifier:"en_US"))).split(separator:",").map(String.init))
        }
        return found
    }
    /// 三十万 is 300,000. Nil for characters that are no number together, such as 一一 or 万一.
    private static func value(_ text:Substring) -> Int? {
        let digits: [Character:Int] = ["零":0,"一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9]
        let units: [Character:Int] = ["十":10,"百":100,"千":1000]
        guard let first = text.first, digits[first] != nil || first == "十", text.count == 1 || text.contains(where:{ units[$0] != nil || "万亿".contains($0) }) else { return nil }
        var total = 0, part = 0, digit = 0
        for c in text {
            if let next = digits[c] { digit = next }
            else if let unit = units[c] { part += (digit == 0 ? 1 : digit) * unit; digit = 0 }
            else { total = (total + part + digit) * (c == "万" ? 10_000 : 100_000_000); part = 0; digit = 0 }
            guard total < 1_000_000_000_000 else { return nil }
        }
        return total + part + digit
    }
    /// Without the code blocks, whose words are English in every language.
    static func prose(_ text:String) -> String { replacing("(?s)```.*?(?:```|$)",in:text) }

    private static func has(_ s:String,_ pattern:String) -> Bool { SpeechRules.has(s,pattern) }
    private static func replacing(_ pattern:String,in s:String,with text:String = "") -> String { SpeechRules.replacing(pattern,in:s,with:text) }
    private static let marks = #"[\s，。！？；：、,.!?;:…“”"'’]+"#
    /// Only the words, without marks and spaces.
    private static func plain(_ text:String) -> String { replacing(marks,in:text.lowercased()) }
    private static let fillers = "嗯|呃|啊|哦|噢|诶|哎|好的?(?=[^不坏处吧吗像多久奇])|行(?=[^不为业程])|对(?=[^不于你我他她方比话])|ok(?:ay)?|那么|那(?![个种些时次边里天])|然后|所以|另外|还有(?=[^没谁])|其实|就是说?|不好意思|谢谢你?|明白了?|了解了?(?=[^你])|没关系|没问题|请问|接下来|下一个问题|第[一二三四五]个问题|最后"
    /// The remark without what leads into it: "好的，那你为什么用哈希表" is "你为什么用哈希表".
    static func core(_ text:String) -> String { replacing("^(?:\(fillers))+(?=.{2})",in:plain(text)) }

    // MARK: What it wants from me
    /// No way to read one of these as two others, or a long row of them takes forever to reject.
    private static let acks = "嗯|呃|啊|哦|噢|诶|哎|哇|哈|呀|嘛|吧|那|好|好的|好了|对|对的|是|是的|行|可以|可以的|没错|明白|明白了|了解|了解了|知道|知道了|懂了|清楚|清楚了|这样|这样子|原来如此|原来是这样|有意思|挺有意思的|很有意思|不错|挺不错的|真不错|挺好的?|很好|非常好|太好了|厉害|很厉害|棒|很棒|谢谢你?|谢谢您|多谢|辛苦了?|没关系|没事|不客气|当然|确实|的确|真的|听起来不错|说得对|说得好|讲得很好|讲得很清楚|说得很清楚|有道理|没问题|ok|okay|yes|yeah|收到|同意|完全同意|你说得对|就这样|不着急|别紧张|慢慢来"
    static func backchannel(_ text:String) -> Bool { has(plain(text),"^(?:\(acks))+$") }
    static func wantsMore(_ text:String) -> Bool {
        has(core(text),"^(?:你|您|请|请你|可以|能|能不能|可不可以|可以不可以|能否)*(?:继续(?:说|讲)?|接着(?:说|讲)|往下(?:说|讲)|然后呢|还有呢|还有吗|再?多(?:说|讲|聊)(?:一)?(?:点|些|几句)|再?(?:说|讲)(?:得)?(?:再)?(?:详细|具体|深入|细)(?:一)?(?:点|些)|再?(?:详细|具体|深入|展开)(?:一?点|一些|地)?(?:说|讲|聊|谈)?(?:说|讲|聊|谈|一下|下|一说|一讲)?)(?:吗|吧|呢|好吗)?$")
    }
    /// They did not hear me, or I did not hear them. The same words are wanted once more.
    static func unheard(_ text:String) -> Bool {
        let s = core(text)
        return length(s) <= 14 && has(s,"没(?:有)?(?:太|大)?听(?:清|到|见)|听不(?:太)?(?:清|到|见)|再(?:说|讲|重复|问)(?:一|1)?(?:遍|次)|重复(?:一)?(?:下|遍)|(?:声音|网络|信号|你).{0,4}(?:断了|断断续续|卡了|卡住|太小)|^(?:你)?(?:刚才|刚刚)?说(?:的)?(?:是)?什么$") && !has(s,"介绍|项目|经历|如果|要是|怎么|怎样")
    }
    /// The words belong to a statement: "没什么", "不管怎么说", "这就是为什么", "我们也不知道为什么".
    /// The rest of a clause, up to where it turns to me: "我们也不确定用哪个，你怎么看".
    private static let others = "(?:(?!(?:你|您)(?:觉得|认为|怎么|会怎么|会选|呢)).)*"
    private static let noAsking = "没(?:有)?(?:什么|啥|多少)(?!.*吗)|(?<![做干学搞责是])什么的|什么(?:都|也)|怎么(?:都|也)|怎么说呢|谁(?:都|也)|哪(?:怕|儿都|里都|个都)|多少(?:都|有点|会)|(?:不管|无论|不论)\(others)|(?:这|那)(?:(?:就|也|正)是(?:我们|我)?|是(?:我们|我))(?:为什么|为何).*|(?:我|我们|他|他们|她|大家|公司|团队|客户)(?:也|都|还|其实|当时|现在|自己|一直|目前)*(?:不知道|不清楚|不确定|没想好|没搞懂|在想|在看|在讨论|在研究|讨论过|会看|会告诉你|会通知你)\(others)|怎么怎么|几乎|好几|几百|几千|几十|十几|几万|随便(?:什么|怎么)|什么时候都|(?<![给跟和帮为向])(?:我|我们)(?:会|可以|来|先)?(?:告诉|通知|说明|讲讲|介绍)(?:你|一下)?[^，。？你]*(?:什么|怎么|如何)[^，。？]*"
    private static let words = "什么|怎么|怎样|如何|为什么|为何|哪(?=[个些种里儿位一年家方类部几门款本条句道份])|谁|多少|几(?=[个年次种人天岁步点层台位门])|多(?=[久长大高快难深])(?!大的|长的|高的|快的|难的)|啥|咋|干嘛|在哪$|(?:你|您).*还是.+$"
    private static let either = "能不能|可不可以|可否|能否|会不会|有没有(?!问题)|是不是|要不要|想不想|喜不喜欢|愿不愿意|知不知道|了不了解|熟不熟悉|算不算|用没用过|做没做过|(?:你|您|它|这个|那个|系统).*是否"
    private static let softly = "一?下|一个|一段|一些|一点|一遍|一道|个|几个|几句|两个|两句|段|点|你|您|自己|出"
    private static let orders = "讲讲|说说|谈谈|聊聊|(?:讲|说|谈|聊)一(?:讲|说|谈|聊)|告诉我|(?:讲|说|谈|聊|介绍|描述|解释|分享|分析|比较|对比|总结|展开|形容|概括|演示|画|估算|算|写|实现|设计|优化|举|列|列举|给|来|做|评价|回答|证明|推导|改|改进)(?:\(softly))|(?:讲|说)(?:清楚|明白|完整)"
    /// "我先介绍一下公司" is about to tell something. "我们聊聊你的项目" asks.
    private static let ours = "^(?:我|我们|咱们|咱|他|她|他们|大家|公司|团队)(?!.*(?:你|您))"
    private static let toYou = "(?:给|跟|和|向|为|帮)(?:你|您)"
    private static let wondering = "(?:想|想要|希望|想请|需要|麻烦|请|让|要)(?:你|您)|(?:想|很想|比较想|也想|就想)(?:听听?|了解|知道|问|请教|看看|聊聊?|深入)|好奇|感兴趣的是|轮到你|到你了|交给你|换你(?!爸|妈|们|的)"
    /// "我想问你几个问题" says that questions are coming.
    private static let announces = "(?:问|有|聊|请教)(?:你|您)?(?:一?下)?(?:一|两|三|几|1|2|3)?(?:个|些|道)?(?:小|简单的|技术|比较难的|关于.{1,8}的)?(?:问题|题|题目)(?:要|想)?(?:问|请教)?(?:一下)?(?:你|您)?$|^(?:你|您|我们|咱们|都|现在|可以)*(?:准备好|开始)(?:了|开始)?(?:吗|吧)?$|(?:发|寄)给你"
    private static let topics = "^(?:你|您)(?:的|对.{1,16}的)?(?:看法|理解|想法|观点|思路|意见|优点|缺点|优势|劣势|职业规划|期望薪资)(?:呢)?$"

    static func asks(_ text:String) -> Bool {
        guard !backchannel(text) else { return false }
        return tidy(text).components(separatedBy:CharacterSet(charactersIn:"。！；\n")).contains { part in
            let s = core(part)
            guard !s.isEmpty, !backchannel(part) else { return false }
            let clauses = part.components(separatedBy:CharacterSet(charactersIn:"，,、"))
            let left = core(clauses.map { replacing(noAsking,in:plain($0)) }.joined())
            // What is left has the word that asks. "我们都不知道为什么，你觉得呢" still asks.
            if has(left,"\(words)|\(either)") { return !has(left,announces) }
            if has(left,"吗$|吗[，,]|(?:你|您)呢$|(?:如果|要是|假如|那|万一|换成).+呢$|(?:你|您).*没有$|^.{1,8}呢$") { return !has(left,"^(?:可以|好|行|对|是)吗$") }
            if part.contains("？") || part.contains("?") { return !has(s,"^(?:真的|是|对|好|行)(?:吗|吧|啊)?$") && !has(s,"(?:对吧|是吧|对不对)$") || has(s,"(?:你|您).*(?:对吧|是吧|对不对)$") }
            if has(s,announces) { return false }
            if has(s,"自我介绍") { return !has(plain(part),"^(?:我|我们)|(?:谢谢|感谢|刚才|听完).*自我介绍") }
            if has(s,topics) || !has(s,ours) && has(s,"\(coding)|^(?!这|那).{2,}的(?:区别|原理|作用|优缺点|优点|缺点|好处|坏处|流程|场景|复杂度)$") { return true }
            // Judged clause by clause: "简历我看过了，讲讲你在壳牌的实习" asks after the comma.
            return clauses.contains { clause in
                let c = replacing(noAsking,in:core(clause))
                guard !c.isEmpty, !has(c,ours), !has(c,"^(?:我|我们)?(?:先|再)?给(?:你|您)"), !has(c,"\(toYou)(?:先|简单|再|详细)*(?:\(orders))") else { return false }
                if has(c,wondering), has(c,"\(orders)|(?:你|您).{2}|关于") { return !has(c,"让你久等|请你稍等|请你放心|麻烦你了") }
                return has(c,"^(?:(?:你|您|请|麻烦|可以|能|先|再|来|就|也|要不|不如|试着|简单|详细|具体|大概|大致|快速|用.{1,8}|按.{1,8}|从.{1,8}|把.{1,16}|给我们?|跟我们?|和我们?|我们|咱们|我|现在|首先|这里|这边|直接|帮我们?|自己|最后|稍微|好好|接着|一起|想)(?=.))*(?:\(orders))(?!得|的是|过了|完了)")
            }
        }
    }
    /// "小李，你来说说" goes to somebody else, as far as the names I have typed can tell.
    static func addressed(_ text:String) -> Bool { !unheard(text) && asks(text) }

    static func cue(_ text:String,prior:String?,kind:Kind?) -> SpeechRules.Cue {
        if prior != nil, wantsMore(text) { return .more }
        if backchannel(text) { return .backchannel }
        let angle = prior == nil ? nil : angle(text,after:kind), s = core(text)
        if prior != nil, has(s,"^(?:时间|空间)?复杂度(?:呢)?$|^(?:优缺点|例子|举例|边界情况|应用场景)(?:呢)?$") { return .question }
        if angle == .hint, !text.contains("？") { return .addendum }
        if addressed(text) || angle == .doubt || angle == .again { return .question }
        if prior != nil, let kind, [.coding,.design,.technical,.ml].contains(kind), addendum(s) { return .addendum }
        return .none
    }
    /// A condition that changes the answer: "假设内存放不下", "另外不能用额外空间".
    private static func addendum(_ s:String) -> Bool {
        guard length(s) >= 3, !has(s,"时间不多|还有.*分钟|今天|下一(?:个|题|轮|部分)|换(?:个|一个)话题|我们(?:团队|公司|这边|部门)") else { return false }
        return has(s,"^(?:假设|假如|如果|要是|补充|注意|但是?|不过|而且|条件是|要求是?|限制是?|前提是|再加|加一个|现在).{3,}|不能用|只能用|不允许|必须|最多|至少|不超过|放不下|每秒|并发|数据量")
    }
    static func cannotWait(_ text:String,cue:SpeechRules.Cue,after prior:Kind?) -> Bool {
        guard cue == .question || cue == .addendum, prior != nil else { return false }
        return length(core(text)) <= 18 && (interrupts(text) || angle(text,after:prior) != nil || cue == .question && length(core(text)) <= 6)
    }
    static func interrupts(_ text:String) -> Bool { has(plain(text),"^(?:等一?下|等等|稍等|打断一?下|不好意思打断|抱歉打断|停一下|先停)") }
    static func leavesFloor(_ text:String) -> Bool {
        let s = core(text)
        return length(s) >= 5 && !backchannel(text) && !unheard(text) && !has(s,"稍等|等一?下|我看一?下|我(?:先|来|再)(?:看|查|记|写|介绍|说|讲|打开|分享)|今天(?:的|我们)|接下来|下一(?:个|题|轮|部分)|分钟|你(?:先|慢慢)想|不着急|屏幕|麦克风|再见|拜拜")
    }
    static func switchesTopic(_ text:String) -> Bool { has(plain(text),"换(?:个|一个|下)?(?:话题|题目|方向|问题)|下一(?:个|道)?(?:问题|题|部分|环节|话题)|聊点别的|说点别的|除了(?:这个|这些)") }

    // MARK: What kind it is
    private static let coding = "(?:写|实现|编写?|手写|敲)(?:一|个|段|出|下|道|一个|一段|一下)*.{0,16}(?:函数|代码|程序|算法|脚本|方法|类|sql|查询)|(?:反转|翻转|合并|遍历|删除|查找|排序).{0,10}(?:链表|数组|字符串|二叉树|列表)|两数之和|力扣|leetcode|算法题|(?:用|拿)(?:python|java|c\\+\\+|javascript|swift|go|sql).{0,4}(?:写|实现)|(?:实现|手写|写)(?:一|个|下).{0,8}(?:缓存|链表|队列|栈|堆|树|排序|锁|查找)|(?:查找|排序|遍历|算法|递归|函数|代码)(?:怎么|如何)(?:写|实现)|(?:怎么|如何)(?:判断|找出?|求|计算|实现).{0,12}(?:链表|数组|字符串|二叉树|环|质数|回文)|给(?:定|你)(?:一个|两个|一组).{0,10}(?:数组|链表|字符串|整数|矩阵|列表|树|图)"
    private static let design = "系统设计|设计(?:一个|一套|一款|个|一下|出)?.{0,14}(?:系统|架构|服务|平台|数据库|接口|应用|app|短链接?|聊天|网站|队列|缓存|流程)|架构(?:一个|一下)|^(?:请|你|来|那)*(?:怎么|如何)?设计(?:一个|一下|一款|个)"
    private static let personal = "自我介绍|(?:介绍|评价|形容|描述)(?:一?下)?(?:你|您)?自己|经历|经验|项目|实习|同事|领导|老板|老师|导师|冲突|分歧|意见不(?:合|一致)|失误|犯.{0,3}错|强项|弱点|职业|规划|未来|五年|三年|最难|成就|骄傲|自豪|薪资|薪水|工资|待遇|爱好|兴趣|平时|业余|大学|专业|学校|毕业|简历|(?:为什么|为何).{0,8}(?:想来|选择|加入|来我们|这个(?:岗位|职位|专业)|我们公司|应聘|申请)|录用你|招你|选你|适合|(?:你|您).{0,6}(?:用过|做过|写过|学过|熟悉|会用|负责|遇到|处理过|学到|参与|带过|合作)|团队(?:合作|协作)|性格|价值观|动力|激励"
    /// These can be mine, and those of a database as well.
    private static let shared = "压力|失败|优点|缺点|优势|劣势|挑战|困难"
    private static let machine = "机器学习|深度学习|大(?:语言)?模型|模型|神经网络|过拟合|训练|推理|(?<![a-z])rag(?![a-z])|提示词|微调|向量|嵌入|transformer|注意力|llm|agent|智能体|幻觉|检索增强|召回率|准确率|梯度|强化学习|监督学习|人工智能|(?<![a-z])ai(?![a-z])"
    private static let technology = "什么是|是什么意思|区别|原理|底层|数据库|索引|事务|线程|进程|协程|死锁|网络|缓存|http|tcp|https|哈希|堆|栈|队列|内存|指针|接口|api|框架|前端|后端|react|python|java|sql|git|docker|编译|操作系统|垃圾回收|面向对象|继承|多态|微服务|负载均衡|分布式|一致性|复杂度|加密|测试|部署|版本控制|浏览器|异步|云计算"
    private static let chat = "(?:想|要)问我|(?:问题|想).{0,4}问(?:我|我们)|最近怎么样|过得|吃(?:饭|了)|天气|周末|你好吗|怎么样啊|路上|心情|累不累"
    static func kind(_ text:String,prior:Kind? = nil) -> Kind {
        let s = plain(text)
        if let prior, [.coding,.design].contains(prior), angle(text,after:prior) != nil { return prior }
        if has(s,coding), !has(s,"(?:你|您).{0,6}(?:写过|做过|经历|项目|写的|平时|用什么|喜欢)|写代码(?:$|几年|多)") { return .coding }
        if has(s,design), !has(s,"(?:你|您).{0,6}(?:设计过|做过|当时|参与)|你(?:的|们)?项目") { return .design }
        if prior == .coding, changes(text) { return .coding }
        if has(s,chat) { return .conversation }
        if has(s,personal) || has(s,shared) && (!has(s,"\(technology)|\(machine)") || has(s,"(?:你|您)(?:自己|个人|身上)?(?:最大)?的?(?:最大的)?(?:\(shared))")) { return .behavioral }
        if has(s,machine) { return .ml }
        if has(s,technology) { return .technical }
        if let prior, !switchesTopic(text), length(core(text)) <= 12 { return prior }
        return has(s,"你|您") ? .behavioral : .technical
    }
    /// "写一个函数反转链表" after another piece of code begins anew. "再写一个递归的版本" does not.
    private static func newProblem(_ text:String) -> Bool {
        let s = core(text)
        return has(s,"^.{0,14}(?:写|实现|设计|编)(?:出)?(?:一个|个|一段|一道|一下)|^给(?:定|你)(?:一|两|几|n)") && !has(s,"第二|另|再写|换|测试|用例|更|版本|改|同样|这个|这段|刚才|上面")
    }
    /// It asks for the code on screen to be changed or done another way.
    static func changes(_ text:String) -> Bool { !newProblem(text) && has(core(text),"改(?:成|一下|进|写)|换(?:成|一种|个(?:方法|思路|写法))|优化|更(?:快|好|简单|省)|(?:不用|别用|不能用|不使用).{1,10}|递归|迭代|原地|一次遍历|加上|支持|重写|只用|用.{1,10}(?:实现|写)") }
    static func explains(_ text:String) -> Bool { has(core(text),"为什么|解释|讲(?:讲|一?下)|说(?:说|一?下)|什么意思|这(?:一行|里|一步|个变量)|复杂度|怎么(?:理解|工作|测试)|作用") && !changes(text) && !newProblem(text) }
    private static let elsewhere = "公司|团队|同事|职业|实习|学校|薪资|简历|你自己|你最|你平时|你有没有|你做过|用过|经历|兴趣|想问我|哪(?:里人|个城市)|写(?:一个|个|一段)|设计(?:一个|个)|实现(?:一个|个)|什么是|区别"
    /// How a remark relates to the answer we are on. Nil when it opens something new.
    static func angle(_ text:String,after prior:Kind?) -> Angle? {
        guard let prior, !switchesTopic(text), !newProblem(text) else { return nil }
        let s = core(text)
        guard (1...24).contains(length(s)) else { return nil }
        if has(s,"(?:没|不)(?:太|大|是很|怎么|有)?(?:听懂|看懂|懂|明白|理解)(?!了你)|换(?:个|种|一种)(?:更简单的?)?(?:说法|方式讲|方式说)|(?:说|讲)(?:得)?(?:简单|通俗)(?:一)?点|通俗") && !has(s,"^(?:我|我们)(?:团队|公司|以前)|如果|怎么|如何|你不懂|你不明白|同事|别人|客户|用户|领导|老板") { return .again }
        if has(s,"(?:你|您)确定|真的假的|真的有(?:这么|那么)|不太(?:可能|合理|现实|相信)|太(?:高|低|夸张|理想)了|有(?:点|些)(?:高|低|夸张|离谱)|(?:听起来|感觉|好像|是不是).{0,6}(?:有问题|不太对|不对|有bug|不对劲)|靠谱吗|凭什么|怎么证明|不对吧") { return .doubt }
        guard prior == .coding || prior == .design || prior == .technical || prior == .ml else { return nil }
        if has(s,"^(?:给你(?:个|一个|一点)?|一个)?(?:小)?提示|^(?:你)?(?:可以|不妨|要不|或者|试试|试着)(?:试试|考虑|想想)?(?:一下)?(?:用|换成|从|把|先).{2,}|(?:你)?(?:漏了|忘了|忽略了|没考虑)|^(?:还)?差一?点|^不(?:太|完全)?对|^(?:这样)?(?:不行|行不通)"), !has(s,"休息|喝|开始|吗$|\(elsewhere)") { return .hint }
        guard !has(s,elsewhere) else { return nil }
        if prior == .coding {
            if changes(text) { return nil }
            if has(s,"复杂度|(?:多|有多)快|(?:占|用)(?:用|了)?多少(?:内存|空间|时间)") { return .cost }
            if has(s,"空(?:的|数组|字符串|列表|输入|链表)|重复|负数|(?:是|为|等于)(?:零|0)|溢出|越界|非法|极端|边界|只有一个|不存在"), asks(text) { return .edge }
            if length(s) <= 14, asks(text) { return .detail }
            return nil
        }
        if prior == .design, length(s) <= 14, asks(text) { return .detail }
        return nil
    }

    // MARK: What I can say before the model has answered
    /// True whatever the answer turns out to be.
    static func opener(_ kind:Kind,_ angle:Angle? = nil,for question:String = "") -> String {
        switch angle {
        case .cost: return "好，我一步一步算一下。"
        case .edge: return "好，我把这种情况代进去看一下。"
        case .detail: return "好，这一块我单独讲一下。"
        case .hint: return "谢谢提醒，我把这一点考虑进去。"
        case .doubt: return "这个问题问得很好，我再核对一下。"
        case .again: return "好的，我换一个更简单的说法。"
        case .remark: return "明白您的意思。"
        case nil: break
        }
        switch kind {
        case .behavioral where has(plain(question),"自我介绍|介绍(?:一?下)?(?:你|您)?自己"): return "好的，那我先简单介绍一下自己。"
        case .behavioral: return "好的，我想一下怎么讲比较清楚。"
        case .coding: return "好的，我先说思路，再写代码。"
        case .design: return "好的，我先确认一下需求，再讲整体的设计。"
        case .ml, .technical: return "好的，我先说结论，再讲原理。"
        case .conversation: return "好，我想一下。"
        }
    }
    static let adjusting = "这样的话，有几个地方要调整，我改一下。"
    static let walkThrough = "好，我讲一下这部分代码。"
    static let checkChange = "好，我看一下前面的解法哪里要改。"
    static let deeper = "好的，我再展开讲一点。"
    static let another = "还有一点值得说。"
    static let deeperStill = "我想先补充为什么这样做，还有这样做可能会出什么问题。您想听哪一部分，我可以重点讲。"
    /// Every sentence that may stand on screen while the model is still thinking. Status texts are not among them.
    static let openers: Set<String> = {
        var all: Set<String> = [adjusting,walkThrough,checkChange,opener(.behavioral,nil,for:"自我介绍")]
        for kind in Kind.allCases { all.insert(opener(kind)) }
        for angle in Angle.allCases { all.insert(opener(.technical,angle)) }
        return all
    }()
    /// Follows the opener when no model has answered in time. It claims nothing about me or about the solution.
    static func fallback(_ kind:Kind,_ angle:Angle? = nil,for question:String = "") -> String {
        switch angle {
        case .cost: return "时间上，要看每个元素被处理了几次。空间上，要看有哪些数据必须一直留到最后。"
        case .edge: return "我会先看这种输入会得到什么结果，再判断这个结果对不对。如果不对，就在最开始单独处理它。"
        case .detail: return "关键是看它存了什么，谁会用到它，出错的时候会怎么样。然后我会选能满足这三点的最简单的做法。"
        case .hint: return "我会先看这个思路省的是时间还是空间，再只改它影响到的那一部分，然后用同一个例子重新验证。"
        case .doubt: return "我会回到定义，用一个小例子验证一遍。如果对不上，我会先查清楚再下结论。"
        case .again: return "我先讲最核心的意思，再举一个小例子。"
        case .remark: return "这一点我可以再展开讲讲，也想听听您这边是怎么看的。"
        case nil: break
        }
        let s = plain(question)
        switch kind {
        case .behavioral where has(s,"自我介绍|介绍(?:一?下)?(?:你|您)?自己"): return "我喜欢做大家真正会用的软件，也很在意它到底管不管用。我的经历里，您对哪一部分感兴趣，我都可以展开讲。"
        case .behavioral where has(s,"为什么|为何"): return "我最看重两点。第一是问题本身，做大家真正需要的东西，我的状态最好。第二是团队，跟比我懂得多的人一起做事，我学得最快。"
        case .behavioral: return "我一般会先把情况弄清楚，因为一开始看到的原因往往不是真正的原因。然后和相关的人商量好下一步，先做最小的一步，再看有没有效果。"
        case .conversation: return "这个问题挺好的。我先从我最了解的部分说起。"
        case .coding: return "我会先写一个最简单、但是正确的解法，用一个小例子和一个空输入验证，再看时间和空间能不能优化。"
        case .design: return "我会先做一个最简单、能跑通的版本，一个服务，一个数据库，数据怎么走要清楚。然后测出哪里慢、哪里容易坏，先改那一部分。"
        case .ml: return "我会先做一个简单的基线，再准备一小批知道正确答案的真实例子。然后每次只改一个地方，看结果有没有真的变好。"
        case .technical: return "我会从最基本的地方讲起，它解决什么问题，内部是怎么工作的，代价是什么。有不确定的细节，我会直接说，并且告诉您我会怎么去查证。"
        }
    }
    /// What needs no model: whether I can hear them, and a yes to how they want to go on.
    static func smallAnswer(_ text:String) -> String? {
        let all = replacing("^(?:(?:你好|您好)(?!吗)|哈喽|喂)+",in:plain(text)), s = core(all)
        guard length(s) <= 12 else { return nil }
        if has(s,"(?:能|可以)?听(?:得|的)?(?:到|见|清)(?:楚)?(?:我|我们|我说话|我的声音|声音)*(?:说话)?(?:吗|吧|么)$|声音(?:清楚|可以|正常|没问题)(?:吗|吧)$") { return "听得到，很清楚。" }
        if has(s,"(?:能|可以)?看(?:得|的)?(?:到|见)(?:我的?|我们的?|这个)?(?:屏幕|共享|画面|题目).*(?:吗|吧|么)$") { return "看得到。" }
        if has(s,"^(?:我们?|咱们)(?:先|就|现在|再|来|从|用|一起|可以|能|直接|接着).*(?:可以|好|行)(?:吗|吧|不好|不行)$"), !has(s,"\(words)|觉得|不太") { return "好的，没问题。" }
        if has(s,"^(?:你|您)?(?:都)?准备好了?(?:吗|没有|没)$") { return "准备好了，可以开始。" }
        // "最后怎么样" asks how it ended.
        if has(all,"^(?:嗯|那)*(?:你|您)(?:今天|最近)?(?:过得)?(?:怎么样|还好吗|好吗)$|^(?:今天|最近)(?:过得)?(?:怎么样|还好吗)$") { return "挺好的，谢谢。您呢？" }
        return nil
    }
    static func joining(_ setting:Setting) -> String {
        switch setting {
        case .faculty: "我们能一起看一下这背后的证据吗？"
        case .coffee: "我很想听听您当时是怎么过来的。"
        case .group: "我们能不能先定下一步，还有做到什么样算成功？"
        default: "我可以补充一点想法吗？"
        }
    }

    // MARK: What the model has to know
    /// Stands at the end of a request. The stored library and the general rules stay the same in both languages, so switching costs nothing.
    static let request = """


    This conversation is in Chinese. Write everything I say aloud in spoken Simplified Chinese, although the instructions, my notes and the examples here are in English.
    Sound like a well-spoken native speaker in an interview: natural, professional and easy to read aloud. Complete, short sentences, mostly under 25 characters.
    No translated phrasing, no written-style wording, no slang, no dashes and no semicolons. Address the other person as 您.
    My notes, cards and prepared references are in English. Retell what they say in Chinese and keep their facts, limits and numbers.
    If a prepared reference answers this question, follow its content and order. Never show me its English text or its id.
    Keep names of projects, companies and tools in English, and technical terms that Chinese engineers say in English, such as API or React. Say other terms in Chinese.
    Write numbers in digits exactly as my notes have them, such as 300,000, without converting them to 万.
    Code and comments inside a code block stay in English. The length given above counts sentences the same way in Chinese.
    """
    static let joiningRequest = "\nThis conversation is in Chinese. Write all three lines in natural spoken Simplified Chinese, not in English."

    /// English words for what people ask most, so that my English notes can be searched until the whole library is in store.
    static func gloss(_ text:String) -> String {
        let s = plain(text), found = glossary.filter { has(s,$0.0) }.map(\.1)
        let named = text.split(whereSeparator:{ !($0.isASCII && ($0.isLetter || $0.isNumber || "+#.".contains($0))) }).map(String.init)
        return (found + named).joined(separator:" ")
    }
    /// The first of them, as the question it is closest to. Nil when none is.
    static func english(_ text:String) -> String? { let s = plain(text); return glossary.first { has(s,$0.0) }?.1 }
    private static let glossary: [(String,String)] = [
        ("自我介绍|介绍(?:一?下)?(?:你|您)?自己","Tell me about yourself."),("最难|最大的(?:挑战|困难)|挑战|困难|棘手","What is the hardest technical problem you have solved?"),
        ("为什么.{0,8}(?:我们|公司|加入|这里)","Why do you want to work here?"),("为什么.{0,8}(?:岗位|职位|软件|工程师)","Why do you want to be a software engineer?"),
        ("为什么.{0,8}(?:专业|计算机)","Why did you study computer science?"),("冲突|分歧|意见不(?:合|一致)","Tell me about a disagreement with a teammate."),
        ("失败|失误|犯.{0,3}错","Tell me about a time you failed."),("缺点|弱点|劣势|不足","What is your greatest weakness?"),("优点|优势|强项","What are your strengths?"),
        ("骄傲|自豪|成就","What project are you most proud of?"),("实习","Tell me about your internship."),("论文|研究|科研","Tell me about your research paper."),
        ("项目","Tell me about a project you built."),("团队|合作|协作","How do you work in a team?"),("压力|截止|期限|来不及","How do you handle pressure and tight deadlines?"),
        ("规划|五年|三年|未来|将来","Where do you see yourself in five years?"),("问我","Do you have any questions for me?"),("反馈|批评","How do you handle feedback?"),
        ("学(?:习)?新|怎么学|自学","How do you learn new technology?"),("测试","How did you test it?"),("录用|招你|选你|适合","Why should we hire you?"),("人工智能|(?<![a-z])ai(?![a-z])|大模型|智能体","How do you use AI tools and evaluate a language model?"),
        ("性能|优化|变快","How did you improve performance?"),("数据库|索引|sql","database index SQL"),("前端|界面","frontend interface React"),("后端|服务器","backend API server"),("爱好|业余|平时","What do you do outside of work?")
    ]
}
