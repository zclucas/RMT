#Requires AutoHotkey v2.0
#Include JsonUtil.ahk

; 名称只作展示。主题编号与视频编号各自独立，已分配的编号不能复用。
class VideoCatalog {
    static DefaultCategories() => Map(1, GetLang("版本更新"), 2, GetLang("指令教学"), 3, GetLang("功能说明"),
        4, GetLang("使用技巧"), 5, GetLang("实战案例"), 6, GetLang("直播答疑"))

    revision := 0
    categories := []
    videos := []
    primary := Map()
    related := Map()

    static Read(path) {
        if (FileGetSize(path) > 2097152)
            throw Error("VideoCatalog size")
        return VideoCatalog(JSON.parse(FileRead(path, "UTF-8"), true))
    }

    static ValidUrl(url) {
        return Type(url) == "String" && StrLen(url) <= 512
            && RegExMatch(url, "^https://(?:(?:www\.)?bilibili\.com/video/(?:BV[A-Za-z0-9]{10}|av[0-9]+)/?(?:\?[pt]=[0-9]+(?:&[pt]=[0-9]+)?)?|(?:www\.)?youtube\.com/watch\?v=[A-Za-z0-9_-]{11}(?:&t=[0-9]+s?)?|youtu\.be/[A-Za-z0-9_-]{11}(?:\?t=[0-9]+s?)?)\z")
    }

    static Label(value) {
        if (Type(value) != "String" || Trim(value) == "" || StrLen(value) > 180 || RegExMatch(value, "[\x00-\x1f]"))
            throw Error("VideoCatalog label")
        return Trim(value)
    }

    __New(data := unset) {
        if !IsSet(data) {
            for id, name in VideoCatalog.DefaultCategories()
                this.categories.Push({id:id, name:name})
            return
        }
        if (Type(data["schema"]) != "Integer" || data["schema"] != 1 || !(data["categories"] is Array) || !data["categories"].Length
            || !(data["videos"] is Array))
            throw Error("VideoCatalog schema")
        this.revision := data["revision"]
        if (Type(this.revision) != "Integer" || this.revision < 1)
            throw Error("VideoCatalog revision")
        cats := Map(), ids := Map()
        for item in data["categories"] {
            id := item["id"]
            if (Type(id) != "Integer" || id < 1 || cats.Has(id))
                throw Error("VideoCatalog category")
            cats[id] := VideoCatalog.Label(item["name"])
            this.categories.Push({id:id, name:cats[id]})
        }
        loop 6 {
            if !cats.Has(A_Index)
                throw Error("VideoCatalog missing category")
        }
        for item in data["videos"] {
            id := item["id"], url := item["url"], cat := item["category"]
            if (Type(id) != "Integer" || id < 10000 || id > 99999 || ids.Has(id) || !cats.Has(cat)
                || Type(url) != "String" || (url != "" && !VideoCatalog.ValidUrl(url)))
                throw Error("VideoCatalog video")
            ids[id] := true
            duration := item["duration"], published := item["publishedOn"]
            if (Type(duration) != "String" || Type(published) != "String")
                throw Error("VideoCatalog metadata " id)
            if (url != "" || duration != "" || published != "") {
                if (!RegExMatch(duration, "^(?:[0-9]{2}:)?[0-5][0-9]:[0-5][0-9]\z") || !RegExMatch(duration, "[1-9]"))
                    throw Error("VideoCatalog duration " id)
                if (!RegExMatch(published, "^[0-9]{4}-[0-9]{2}-[0-9]{2}\z")
                    || !IsTime(StrReplace(published, "-", "") "000000"))
                    throw Error("VideoCatalog publishedOn " id)
            }
            video := {id:id, title:VideoCatalog.Label(item["title"]), category:cat, url:url, duration:duration, publishedOn:published,
                topic:item["primaryTopics"].Length ? item["primaryTopics"][1] : 0}
            seen := Map()
            for key, index in Map("primaryTopics", this.primary, "relatedTopics", this.related) {
                if !(item[key] is Array)
                    throw Error("VideoCatalog topics")
                for topic in item[key] {
                    if (Type(topic) != "Integer" || topic < 10000 || topic > 99999 || seen.Has(topic))
                        throw Error("VideoCatalog topic")
                    seen[topic] := true
                    if (url == "")
                        continue
                    if !index.Has(topic)
                        index[topic] := []
                    index[topic].Push(video)
                }
            }
            if (url != "")
                this.videos.Push(video)
        }
    }
}
