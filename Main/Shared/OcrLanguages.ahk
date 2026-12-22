#Requires AutoHotkey v2.0

; 语言选择按引擎保存；RapidOCR 的统一模型不需要切换语言文件。
class OcrLanguages {
    static RapidModels := ["tiny", "small", "medium"]

    static IsRapid(engine := "") {
        if (engine == "")
            engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        return engine == "RapidOCR" || engine == "RapidOCRLite"
    }

    static RapidIndex(model) {
        for index, grade in this.RapidModels
            if (grade == model)
                return index
        return 1
    }

    static RapidLabels() => [GetLang("微型"), GetLang("小型"), GetLang("中型")]

    static Tesseract := Map("chi_sim", "简体中文", "chi_tra", "繁体中文", "eng", "英语",
        "deu", "德语", "spa", "西班牙语", "fra", "法语", "ita", "意大利语", "tur", "土耳其语")

    static InstalledTesseract() {
        languages := []
        loop files RmtPaths.App("Plugins\TesseractOcr\tessdata\*.traineddata") {
            SplitPath(A_LoopFileName, , , , &code)
            if (code != "osd" && code != "equ" && A_LoopFileSize > 0)
                languages.Push(code)
        }
        return languages
    }

    static Engines := ["RapidOCR", "RapidOCRLite", "Tesseract OCR", "Windows OCR"]

    static Present(path) {
        try return FileGetSize(RmtPaths.App("Plugins\" path)) > 0
        return false
    }

    static ModelReady(model) {
        dir := "RapidOcr\" (model == "tiny" ? "ch_models" : "models\" model) "\"
        for kind in ["det", "rec"] {
            stem := model == "tiny" ? "ch_PP-OCRv6_" kind : "PP-OCRv6_" kind "_" model
            if !this.Present(dir stem ".onnx")
                return false
        }
        return this.Present(dir "ppocrv6_" model "_dict.txt")
    }

    ; 只解析本次可用资源，不改写首选配置。
    static Probe(engine) {
        state := {engine: engine, languages: [], language: "", model: "", reason: "", notice: ""}
        if this.IsRapid(engine) {
            dll := engine == "RapidOCR" ? "RapidOcrOnnx.dll" : "rapidocrlite.dll"
            if !this.Present(engine "\" (A_PtrSize * 8) "bit\" dll)
                state.reason := GetLang("OCR 组件缺失，请在扩展与下载中检查安装。")
            preferred := MainSoftData.RapidOcrModel
            if this.ModelReady(preferred)
                state.model := preferred
            else {
                for model in this.RapidModels {
                    if (model != preferred && this.ModelReady(model)) {
                        state.model := model
                        break
                    }
                }
            }
            if (state.model == "" && state.reason == "")
                state.reason := GetLang("请先在“扩展与下载”的 OCR 页下载该模型。")
            else if (state.model != preferred && state.reason == "")
                state.notice := Format(GetLang("{} 不可用，临时使用 {}。"), preferred, state.model)
            return state
        }
        if (engine == "Windows OCR") {
            state.languages := WindowsOcr.InstalledLanguages()
            if !state.languages.Length
                state.reason := GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。")
        } else if (engine == "Tesseract OCR") {
            bin := "TesseractOcr\" (A_PtrSize == 8 ? "x64" : "x86") "\"
            state.languages := this.InstalledTesseract()
            if (!this.Present(bin "tesseract50.dll") || !this.Present(bin "leptonica-1.82.0.dll"))
                state.reason := GetLang("OCR 组件缺失，请在扩展与下载中检查安装。")
            else if !state.languages.Length
                state.reason := GetLang("请在 OCR 页下载识别语言包。")
        } else
            throw Error("不支持的 OCR 引擎：" engine)
        preferred := this.Selected(engine)
        for code in state.languages {
            if (preferred = code) {
                state.language := code
                return state
            }
            if (engine == "Tesseract OCR")
                state.language .= (state.language == "" ? "" : "+") code
        }
        if (preferred != "" && state.reason == "")
            state.notice := Format(GetLang("{} 不可用，临时使用 {}。"), preferred, GetLang("自动"))
        return state
    }

    static Choices(state) {
        engine := state.engine
        choices := [{key: "", label: GetLang(state.reason == "" ? "自动" : "不可用")}]
        if this.IsRapid(engine) {
            if state.reason == ""
                choices[1].label := GetLang(state.model == "tiny" ? "自动（49种语言）" : "自动（50种语言）")
            return choices
        }
        selected := this.Selected(engine)
        found := false
        for code in state.languages {
            label := engine == "Tesseract OCR" ? GetLang(this.Tesseract.Get(code, code)) : code
            if selected = code
                found := true
            choices.Push({key: code, label: label})
        }
        if (selected != "" && !found)
            choices.Push({key: selected, label: selected " (" GetLang("不可用") ")", missing: true})
        return choices
    }

    static Selected(engine := "") {
        if engine == ""
            engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        return engine == "Tesseract OCR" ? MainSoftData.TesseractOcrLanguage
            : engine == "Windows OCR" ? MainSoftData.WindowsOcrLanguage : ""
    }
}
