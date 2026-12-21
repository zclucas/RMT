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

    static Choices(engine := "") {
        if engine == ""
            engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        choices := [{key: "", label: GetLang("自动")}]
        switch engine {
            case "RapidOCR", "RapidOCRLite": choices[1].label := GetLang(MainSoftData.RapidOcrModel == "tiny" ? "自动（49种语言）" : "自动（50种语言）")
            case "Tesseract OCR":
                for code in this.InstalledTesseract()
                    choices.Push({key: code, label: GetLang(this.Tesseract.Get(code, code))})
                selected := MainSoftData.TesseractOcrLanguage
                if (selected != "" && !FileExist(RmtPaths.App("Plugins\TesseractOcr\tessdata\" selected ".traineddata")))
                    choices.Push({key: selected, label: GetLang(this.Tesseract.Get(selected, selected))})
            case "Windows OCR":
                for tag in WindowsOcr.LanguageOptions()
                    if tag != GetLang("自动")
                        choices.Push({key: tag, label: tag})
        }
        return choices
    }

    static Selected(engine := "") {
        if engine == ""
            engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        return engine == "Tesseract OCR" ? MainSoftData.TesseractOcrLanguage
            : engine == "Windows OCR" ? MainSoftData.WindowsOcrLanguage : ""
    }

    static TesseractSelection() {
        selected := MainSoftData.TesseractOcrLanguage
        if selected != ""
            return selected
        languages := this.InstalledTesseract()
        if !languages.Length
            throw Error(GetLang("请在 OCR 页下载识别语言包。"))
        result := ""
        for code in languages
            result .= (result == "" ? "" : "+") code
        return result
    }
}
