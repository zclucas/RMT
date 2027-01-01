#Requires AutoHotkey v2.0

; F9 及更早版本的内联动作可能写入当时的译文。只回读旧动作，不加入新建列表。
Compat13_RmtAction(value) {
    switch Trim(value) {
        case "打开浮窗界面", "Schwebendes Panel öffnen", "Open Floating Panel", "Abrir panel flotante", "Ouvrir le panneau flottant", "Apri pannello mobile", "Yüzen paneli aç", "開啟浮窗介面":
            return "打开浮窗"
        case "关闭界面窗口", "UI-Fenster schließen", "Close UI Window", "Cerrar ventana UI", "Fermer la fenêtre d'interface utilisateur", "Finestra dell'interfaccia utente", "Arayüz Penceresini Kapat", "關閉介面視窗":
            return "关闭浮窗"
        case "截图", "Bildschirmfoto", "Screenshot", "Captura de pantalla", "Capture d’écran", "Cattura schermo", "Ekran görüntüsü", "截圖":
            return "截图"
        case "截图提取文本", "Texterfassung", "Text Capture", "Captura de texto", "Saisie du texte", "Cattura del testo", "Ekran görüntüsünden metin çıkar", "截圖提取文字":
            return "截图提取文本"
    }
    return ""
}

Compat13_CaptureAction(key) => key == "截图" || key == "截图提取文本"
