
    ; ============ 特别感谢页 ============
    BuildThankTab() {
        ; §23 Panel_ 编号 = TableInfo 位置：表集合新增「网络宏」后 Thank 起顺延 +1，改按 Symbol 动态取位
        p := "Panel_" GetTableIndexByID("Thank")
        Add := (x) => this.ui.Update(p, "AddXamlItem", x)
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        wall := '<Border ' ns ' Margin="0,2,0,14" Padding="16,14" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource Accent}" BorderThickness="1.25" CornerRadius="8"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><StackPanel><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE734;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Foreground="{DynamicResource TextLink}" FontSize="15" Margin="0,0,8,0"/><TextBlock Text="' this._XmlEsc(GetLang("若梦星河")) '" FontSize="15" FontWeight="Bold" Foreground="{DynamicResource TextMain}"/></StackPanel><TextBlock Text="' this._XmlEsc(GetLang("这里会逐步收录支持者留言、开发者贡献与开源项目，也会记录让 RMT 持续成长的每一份善意与协作。")) '" TextWrapping="Wrap" FontSize="11" Foreground="{DynamicResource TextSub}" Margin="0,7,16,0"/><TextBlock Text="' this._XmlEsc(GetLang("提示：收录数据会在版本更新时统一更新。")) '" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource Accent}" Margin="0,5,0,0"/></StackPanel><Border Grid.Column="1" VerticalAlignment="Center" Margin="10,0,0,0">' this._ThankLinkButton("https://rmt.ruomengtu.com/supporters/", GetLang("打开若梦星河"), "&#xE734;") '</Border></Grid></Border>'
        Add(wall)
        Add('<ContentControl ' ns ' Name="ThankSponsorHost" HorizontalAlignment="Stretch" HorizontalContentAlignment="Stretch" Visibility="Collapsed"/>')

        contributors := '<StackPanel><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . this._ThankContributor(0, 0, "zclucas", "Z", this._GetBuiltInThankImage("zclucas"), "https://github.com/zclucas", "项目主创", "0,0,5,5")
            . this._ThankContributor(0, 1, "yun", "Y", this._GetBuiltInThankImage("yun"), "https://github.com/yunkuangao", "核心维护", "5,0,0,5")
            . this._ThankContributor(1, 0, "boxstudy", "B", this._GetBuiltInThankImage("boxstudy"), "https://github.com/boxstudy", "核心维护", "0,5,5,0")
            . this._ThankContributor(1, 1, "Ayu", "A", "", "", "功能测试", "5,5,0,0")
            . '</Grid><WrapPanel Margin="0,4,0,0">'
            ; 按首次提出贡献排序：GitHub #1、Gitee !2、GitHub #9、#93、#313、#315、#378。
            . this._ThankCodeContributor("GushuLily", "G", this._GetBuiltInThankImage("gushulily"), "https://github.com/GushuLily")
            . this._ThankCodeContributor("张正波", "张", "", "https://gitee.com/bogezzb")
            . this._ThankCodeContributor("sovaedv776", "S", this._GetBuiltInThankImage("sovaedv776"), "https://github.com/sovaedv776")
            . this._ThankCodeContributor("T8numen", "T", this._GetBuiltInThankImage("t8numen"), "https://github.com/T8numen")
            . this._ThankCodeContributor("olekeep", "O", this._GetBuiltInThankImage("olekeep"), "https://github.com/olekeep")
            . this._ThankCodeContributor("mywen35-beep", "M", this._GetBuiltInThankImage("mywen35-beep"), "https://github.com/mywen35-beep")
            . this._ThankCodeContributor("burakceliks", "B", this._GetBuiltInThankImage("burakceliks"), "https://github.com/burakceliks")
            . '</WrapPanel></StackPanel>'

        ; 按 GitHub Star 降序，同 Star 按 Fork 降序；2026-12-08 核对，按行从左到右排列。
        oss := '<Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . this._ThankProject(0, 0, "&#xE8C1;", "PaddleOCR", "文字检测与识别模型工具库。", "https://github.com/PaddlePaddle/PaddleOCR", "0,0,5,5")
            . this._ThankProject(0, 1, "&#xE91B;", "OpenCV", "计算机视觉与图像处理库。", "https://github.com/opencv/opencv", "5,0,0,5")
            . this._ThankProject(1, 0, "&#xE8C1;", "Tesseract OCR", "多语言文字识别引擎。", "https://github.com/tesseract-ocr/tesseract", "0,5,5,5")
            . this._ThankProject(1, 1, "&#xE8BD;", "Discourse", "社区论坛与讨论平台。", "https://github.com/discourse/discourse", "5,5,0,5")
            . this._ThankProject(2, 0, "&#xE720;", "sherpa-onnx", "语音识别与关键词检测引擎。", "https://github.com/k2-fsa/sherpa-onnx", "0,5,5,5")
            . this._ThankProject(2, 1, "&#xE765;", "AutoHotkey v2", "Windows 热键与自动化脚本语言。", "https://github.com/AutoHotkey/AutoHotkey", "5,5,0,5")
            . this._ThankProject(3, 0, "&#xE943;", "Newtonsoft.Json", ".NET JSON 序列化与解析库。", "https://github.com/JamesNK/Newtonsoft.Json", "0,5,5,5")
            . this._ThankProject(3, 1, "&#xE8C1;", "RapidOCR", "文字检测与识别工具。", "https://github.com/RapidAI/RapidOCR", "5,5,0,5")
            . this._ThankProject(4, 0, "&#xE7FC;", "ViGEm Bus", "虚拟 Xbox 与 DS4 手柄驱动。", "https://github.com/nefarius/ViGEmBus", "0,5,5,5")
            . this._ThankProject(4, 1, "&#xED14;", "ZXing.Net", "条码与二维码编解码库。", "https://github.com/micjahn/ZXing.Net", "5,5,0,5")
            . this._ThankProject(5, 0, "&#xE91B;", "Leptonica", "图像处理与分析库。", "https://github.com/DanBloomberg/leptonica", "0,5,5,5")
            . this._ThankProject(5, 1, "&#xE765;", "Interception", "底层键盘与鼠标输入驱动。", "https://github.com/oblitum/Interception", "5,5,0,5")
            . this._ThankProject(6, 0, "&#xE839;", "usbip-win2", "Windows USB/IP 驱动。", "https://github.com/vadimgrn/usbip-win2", "0,5,5,5")
            . this._ThankProject(6, 1, "&#xE722;", "ScreenCapture", "屏幕截图与图像标注工具。", "https://github.com/xland/ScreenCapture", "5,5,0,5")
            . this._ThankProject(7, 0, "&#xE76E;", "PSD2Live / p2l-runtime", "PSD 角色模型与动画运行时。", "https://github.com/tsunehimatoi/psd2live", "0,5,5,5")
            . this._ThankProject(7, 1, "&#xE943;", "AutoHotInterception", "AutoHotkey 的 Interception 驱动封装。", "https://github.com/evilC/AutoHotInterception", "5,5,0,5")
            . this._ThankProject(8, 0, "&#xE713;", "Tomlyn", ".NET TOML 解析与序列化库。", "https://github.com/xoofx/Tomlyn", "0,5,5,5")
            . this._ThankProject(8, 1, "&#xE8C1;", "Sdcb.SimdPaddleOCR", "基于 SIMD 的 C# 文字识别库。", "https://github.com/sdcb/SimdPaddleOCR", "5,5,0,5")
            . this._ThankProject(9, 0, "&#xE8B7;", "ahk2_lib", "AutoHotkey v2 常用工具库。", "https://github.com/thqby/ahk2_lib", "0,5,5,5")
            . this._ThankProject(9, 1, "&#xE88E;", "VIIPER", "虚拟 USB 输入设备工具。", "https://github.com/Alia5/VIIPER", "5,5,0,5")
            . this._ThankProject(10, 0, "&#xE9F5;", "ONNX Runtime", "跨平台机器学习模型推理引擎。", "https://github.com/microsoft/onnxruntime", "0,5,5,5")
            . this._ThankProject(10, 1, "&#xE737;", "AHK-XAML", "AutoHotkey 的 XAML/WPF 界面框架。", "https://github.com/owhs/ahk-xaml", "5,5,0,5")
            . this._ThankProject(11, 0, "&#xE8C1;", "Descolada/OCR", "使用 Windows 内置 OCR，需安装系统识别语言。", "https://github.com/Descolada/OCR", "0,5,5,0")
            . this._ThankProject(11, 1, "&#xE774;", "CDP-for-CPP", "Chrome DevTools Protocol C++ 客户端库。", "https://github.com/ByteAshen/CDP-for-CPP", "5,5,0,0")
            . '</Grid>'

        cocreate := '<StackPanel>'
            . this._ThankInfoBlock("&#xE8D7;", GetLang("感谢若梦兔守护者的支持与陪伴。每一份信任都让 RMT 能够持续维护、不断成长。"), "0,0,0,7")
            . this._ThankInfoBlock("&#xE946;", GetLang("有效的 Bug 反馈与需求建议、社区答疑和配置分享，都是 RMT 的共创力量。参与的伙伴会收录在若梦星河。"), "0")
            . '</StackPanel>'
        community := '<StackPanel><TextBlock Text="' this._XmlEsc(GetLang("感谢在社区中积极交流、提出建议、协助答疑的每一位群友。")) '" TextWrapping="Wrap" FontSize="11" Foreground="{DynamicResource TextSub}" Margin="0,0,0,9"/><WrapPanel>'
            . this._ThankNickname("AYu") this._ThankNickname("万年置伞") this._ThankNickname("别说*不下啦") this._ThankNickname("仰望") this._ThankNickname("话听") this._ThankNickname("yun") this._ThankNickname("小足")
            . '</WrapPanel></StackPanel>'

        layout := '<Grid ' ns ' Margin="0,0,0,14"><Grid.ColumnDefinitions><ColumnDefinition Width="1.55*"/><ColumnDefinition Width="0.85*"/></Grid.ColumnDefinitions><Border Grid.Column="0" Margin="0,0,7,0" VerticalAlignment="Top">'
            . this._HelpCard(GetLang("开源项目支持"), "&#xE8B7;", oss, GetLang("致谢以下开源项目"), "0", false, 30)
            . '</Border><StackPanel Grid.Column="1" Margin="7,0,0,0">'
            . this._HelpCard(GetLang("项目贡献"), "&#xE716;", contributors, GetLang("感谢同行"), "0,0,0,14", false, 30)
            . this._HelpCard(GetLang("社区活跃伙伴"), "&#xE902;", community, GetLang("QQ 昵称"), "0,0,0,14", false, 30)
            . this._HelpCard(GetLang("守护与共创"), "&#xE8D4;", cocreate, "", "0", false, 30)
            . '</StackPanel></Grid>'
        Add(layout)
        this._thankReady := true
        this._FlushLinks()
        this.ApplyThankSponsors()
    }

    ; 有赞助时显示在致谢内容上方。回包晚于页面构建时，由 ApplyRMTServerRsp 再调用。
    ApplyThankSponsors() {
        global RMT_Sponsors
        if (!this._thankReady)
            return
        if (!IsSet(RMT_Sponsors) || !(RMT_Sponsors is Array))
            RMT_Sponsors := LoadSponsorList()
        ; 预加载只使用本地缓存，等用户进入致谢页再补缺失的图片。
        allowDownload := MainSoftData.TableIndex == GetTableIndexByID("Thank")
        queued := this._linkQueue.Length
        shown := []
        for sp in RMT_Sponsors {
            localPath := EnsureSponsorLogo(sp.Has("logo") ? sp["logo"] : "", allowDownload)
            if (localPath == "")
                continue
            shown.Push(Map(
                "name", sp.Has("name") ? sp["name"] : "",
                "logo", RmtPaths.ImageSource(localPath),
                "url", sp.Has("url") ? sp["url"] : ""
            ))
        }
        key := JSON.stringify(shown, 0)
        if (key == this._thankSponsorKey)
            return
        if (shown.Length < 1) {
            try this.ui.Update("ThankSponsorHost", "Visibility", "Collapsed")
            this._thankSponsorShown := false
            this._thankSponsorKey := key
            return
        }
        ; 「感谢支持」与「QQ 昵称」同走提示文字：字号 11、常规字重
        body := '<StackPanel Name="ThankSponsorLogos" HorizontalAlignment="Stretch"/>'
        card := this._HelpCard(GetLang("企业赞助"), "&#xE731;", body, GetLang("感谢支持"), "0,0,0,14", false, 30)
        try {
            this.ui.Update("ThankSponsorHost", "AddXamlItem", card)
            this.ui.Update("ThankSponsorHost", "Visibility", "Visible")
        } catch as e {
            try RMTLogDiag("支持页", "渲染赞助卡片失败: " e.Message)
            while (this._linkQueue.Length > queued)
                this._linkQueue.Pop()
            return
        }
        this._thankSponsorShown := true
        this._thankSponsorKey := key
        ; logo 一次性交给引擎，分行与居中由引擎的 FlowLayout 完成：宽度变化时引擎自己重排，
        ; 这里不监听 SizeChanged，也不回读 ActualWidth。
        for sp in shown {
            try this.ui.Update("ThankSponsorLogos", "AddXamlItem", this._ThankSponsorLogo(sp))
        }
        try this.ui.Update("ThankSponsorLogos", "FlowLayout", "124")
        this._FlushLinks()
    }

    ; 圆形描边 100×100 logo，悬停时在指针上方弹出企业名称，点击打开链接
    _ThankSponsorLogo(sp) {
        name := sp["name"] != "" ? sp["name"] : GetLang("企业赞助")
        logo := sp["logo"]
        url := sp["url"]
        tip := '<Button.ToolTip><ToolTip Placement="Mouse" HorizontalOffset="12" VerticalOffset="-32" Padding="8,3" FontSize="11" Background="{DynamicResource DropdownBg}" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><TextBlock Text="' this._XmlEsc(name) '" FontSize="11"/></ToolTip></Button.ToolTip>'
        ; 填充和描边由同一个 Ellipse 绘制，避免独立图片、固定裁切坐标与外框错位。
        ; 高度绑定实际宽度：引擎对 100 DIP 宽高的缩放阈值不同，不能分别写死。
        img := '<Ellipse Stroke="{DynamicResource OutlineStroke}" StrokeThickness="1"><Ellipse.Fill><ImageBrush ImageSource="' this._XmlEsc(logo) '" Stretch="Uniform"/></Ellipse.Fill></Ellipse>'
        ; 遮罩与圆形内缘同步布局，沿用图片透明度，悬停时轻微压暗。
        tpl := '<Button.Template><ControlTemplate TargetType="Button"><Grid Width="100" Height="{Binding ActualWidth, RelativeSource={RelativeSource Self}}" Background="Transparent"><ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Stretch"/><Ellipse x:Name="HoverTint" Margin="1" Fill="#606060" Opacity="0" IsHitTestVisible="False"><Ellipse.OpacityMask><ImageBrush ImageSource="' this._XmlEsc(logo) '" Stretch="Uniform"/></Ellipse.OpacityMask></Ellipse></Grid><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="HoverTint" Property="Opacity" Value="0.18"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>'
        cursor := "Arrow"
        btnName := ""
        if (url != "") {
            this._linkCounter := this._linkCounter + 1
            btnName := "ThankSponsor_" this._linkCounter
            this._linkQueue.Push({ name: btnName, url: url, event: "Click" })
            cursor := "Hand"
        }
        nameAttr := btnName == "" ? "" : ' Name="' btnName '"'
        ; 此片段单独交给 XamlReader.Parse，不能继承宿主的默认命名空间或 x:Null 声明。
        return '<Button xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"' nameAttr ' Cursor="' cursor '" Background="Transparent" BorderBrush="Transparent" BorderThickness="0" Padding="0" Margin="12,8" FocusVisualStyle="{x:Null}">' tpl tip img '</Button>'
    }

    _ThankLinkButton(url, text, glyph := "&#xE8A7;") {
        this._linkCounter := this._linkCounter + 1
        name := "ThankLink_" this._linkCounter
        this._linkQueue.Push({ name: name, url: url, event: "Click" })
        return '<Button Name="' name '" Cursor="Hand" MinHeight="35" Padding="15,7" VerticalContentAlignment="Center" Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1">' this._ThankSoftHoverTemplate() '<StackPanel Orientation="Horizontal"><TextBlock Text="' glyph '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{DynamicResource TextLink}" Margin="0,0,6,0" VerticalAlignment="Center"/><TextBlock Text="' this._XmlEsc(text) '" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource TextMain}" VerticalAlignment="Center"/><TextBlock Text="&#xE8A7;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="9" Foreground="{DynamicResource TextLink}" Margin="6,0,0,0" VerticalAlignment="Center"/></StackPanel></Button>'
    }

    ; 特别感谢页的可点击卡片沿用设置左侧分类的柔和悬停底色，避免默认按钮高亮过重。
    _ThankSoftHoverTemplate() {
        return '<Button.Template><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="5"><ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>'
    }

    _ThankContributor(row, col, title, initial, image, url, role, margin) {
        avatar := this._ThankAvatar(initial, image)
        content := '<Grid Margin="9,7"><Grid.ColumnDefinitions><ColumnDefinition Width="53"/><ColumnDefinition Width="*"/>' (url != "" ? '<ColumnDefinition Width="18"/>' : '') '</Grid.ColumnDefinitions>' avatar '<StackPanel Grid.Column="1" VerticalAlignment="Center"><TextBlock Text="' this._XmlEsc(title) '" TextWrapping="Wrap" FontSize="11" FontWeight="Bold" Foreground="{DynamicResource TextMain}"/><TextBlock Text="' this._XmlEsc(GetLang(role)) '" TextWrapping="Wrap" FontSize="9" Foreground="{DynamicResource TextSub}" Margin="0,2,0,0"/></StackPanel>'
        if (url != "") {
            this._linkCounter += 1
            name := "ThankContributor_" this._linkCounter
            this._linkQueue.Push({ name: name, url: url, event: "Click" })
            content .= '<TextBlock Grid.Column="2" Text="&#xE8A7;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{DynamicResource TextLink}" HorizontalAlignment="Right" VerticalAlignment="Center"/></Grid>'
            content := '<Button Name="' name '" Cursor="Hand" Background="Transparent" BorderThickness="0" Padding="0" HorizontalContentAlignment="Stretch">' this._ThankSoftHoverTemplate() content '</Button>'
        } else {
            content .= '</Grid>'
        }
        return '<Border Grid.Row="' row '" Grid.Column="' col '" Margin="' margin '" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1" CornerRadius="6">' content '</Border>'
    }

    _ThankAvatar(initial, image, size := 44) {
        if (image != "")
            return '<Ellipse Width="' size '" Height="' size '" VerticalAlignment="Center" HorizontalAlignment="Center" Stroke="{DynamicResource OutlineStroke}" StrokeThickness="1"><Ellipse.Fill><ImageBrush ImageSource="' this._XmlEsc(image) '" Stretch="UniformToFill"/></Ellipse.Fill></Ellipse>'
        return '<Border Width="' size '" Height="' size '" CornerRadius="' (size / 2) '" VerticalAlignment="Center" HorizontalAlignment="Center" Background="{DynamicResource IconBadgeBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><TextBlock Text="' this._XmlEsc(initial) '" FontSize="16" FontWeight="Bold" Foreground="{DynamicResource Accent}" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
    }

    _ThankCodeContributor(title, initial, image, url) {
        this._linkCounter += 1
        name := "ThankCodeContributor_" this._linkCounter
        this._linkQueue.Push({ name: name, url: url, event: "Click" })
        tpl := '<Button.Template><ControlTemplate TargetType="Button"><Grid Background="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/><Ellipse x:Name="HoverTint" Margin="1" Fill="#404040" Opacity="0" IsHitTestVisible="False"/></Grid><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="HoverTint" Property="Opacity" Value="0.18"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>'
        return '<Button Name="' name '" Cursor="Hand" Width="44" Height="44" Margin="0,6,10,0" Background="Transparent" BorderBrush="Transparent" BorderThickness="0" Padding="0" FocusVisualStyle="{x:Null}" ToolTip="' this._XmlEsc(title) '">' tpl this._ThankAvatar(initial, image) '</Button>'
    }

    _ThankProject(row, col, glyph, title, description, url, margin) {
        this._linkCounter := this._linkCounter + 1
        name := "ThankProject_" this._linkCounter
        this._linkQueue.Push({ name: name, url: url, event: "Click" })
        logo := this._GetBuiltInThankImage(title)
        ; 长字标只展示可识别的图形部分；SourceRect 为原图像素，不修改图片资源。
        crop := title = "Discourse" ? "10,10,66,66" : title = "ONNX Runtime" ? "24,28,80,84" : ""
        if (logo != "" && crop != "")
            projectIcon := '<Image Width="32" Height="32" Stretch="Uniform"><Image.Source><CroppedBitmap SourceRect="' crop '"><CroppedBitmap.Source><BitmapImage UriSource="' this._XmlEsc(logo) '"/></CroppedBitmap.Source></CroppedBitmap></Image.Source></Image>'
        else if (logo != "")
            projectIcon := '<Image Source="' this._XmlEsc(logo) '" Width="32" Height="32" Stretch="Uniform"/>'
        else
            projectIcon := '<TextBlock Text="' glyph '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="{DynamicResource TextLink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
        return '<Border Grid.Row="' row '" Grid.Column="' col '" Margin="' margin '" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1" CornerRadius="6"><Button Name="' name '" Cursor="Hand" Background="Transparent" BorderThickness="0" Padding="0" HorizontalContentAlignment="Stretch">' this._ThankSoftHoverTemplate() '<Grid Margin="10,8"><Grid.ColumnDefinitions><ColumnDefinition Width="46"/><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/></Grid.ColumnDefinitions><Border Width="38" Height="38" CornerRadius="8" VerticalAlignment="Center" Background="{DynamicResource IconBadgeBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1">' projectIcon '</Border><StackPanel Grid.Column="1" VerticalAlignment="Center"><TextBlock Text="' this._XmlEsc(title) '" TextWrapping="Wrap" FontSize="11" FontWeight="Bold" Foreground="{DynamicResource TextMain}"/><TextBlock Text="' this._XmlEsc(GetLang(description)) '" TextWrapping="Wrap" FontSize="9" Foreground="{DynamicResource TextSub}" Margin="0,2,0,0"/></StackPanel><TextBlock Grid.Column="2" Text="&#xE8A7;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{DynamicResource TextLink}" HorizontalAlignment="Right" VerticalAlignment="Center"/></Grid></Button></Border>'
    }

    _ThankInfoBlock(glyph, text, margin := "0") {
        return '<Border Margin="' margin '" Padding="10" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1" CornerRadius="6"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="30"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="' glyph '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="{DynamicResource TextLink}" VerticalAlignment="Center"/><TextBlock Grid.Column="1" Text="' this._XmlEsc(text) '" TextWrapping="Wrap" FontSize="10" Foreground="{DynamicResource TextMain}"/></Grid></Border>'
    }

    _ThankNickname(text) {
        return '<Border Margin="0,0,7,7" Padding="8,4" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1" CornerRadius="5"><TextBlock Text="' this._XmlEsc(text) '" FontSize="10" Foreground="{DynamicResource TextMain}"/></Border>'
    }

    _GetBuiltInThankImage(id) {
        static paths := Map()
        static files := Map(
            "boxstudy", "Contributors\boxstudy.jpg",
            "burakceliks", "Contributors\burakceliks.png",
            "gushulily", "Contributors\gushulily.jpg",
            "mywen35-beep", "Contributors\mywen35-beep.jpg",
            "olekeep", "Contributors\olekeep.png",
            "sovaedv776", "Contributors\sovaedv776.png",
            "t8numen", "Contributors\t8numen.jpg",
            "yun", "Contributors\yun.jpg",
            "zclucas", "Contributors\zclucas.jpg",
            "Discourse", "Projects\discourse.png",
            "OpenCV", "Projects\opencv.png",
            "ViGEm Bus", "Projects\vigem-bus.png",
            "AutoHotkey v2", "Projects\autohotkey.png",
            "ONNX Runtime", "Projects\onnxruntime.png",
            "VIIPER", "Projects\viiper.png",
            "usbip-win2", "Projects\usbip-win2.png",
            "ZXing.Net", "Projects\zxing-net.png",
            "PSD2Live / p2l-runtime", "Projects\psd2live.png",
            "Newtonsoft.Json", "Projects\newtonsoft-json.png",
            "Tomlyn", "Projects\tomlyn.png",
            "ScreenCapture", "Projects\screencapture.png")
        ; 裁切图必须覆盖 SourceRect，1×1 占位图不能用于 CroppedBitmap。
        minWidth := id = "Discourse" ? 76 : id = "ONNX Runtime" ? 104 : 1
        minHeight := id = "Discourse" ? 76 : id = "ONNX Runtime" ? 112 : 1
        if (paths.Has(id) && RmtThankImageValid(paths[id], minWidth, minHeight))
            return RmtPaths.ImageSource(paths[id])
        if (!files.Has(id))
            return ""
        tempPath := RmtPaths.Cache("Avatars\" files[id])
        ; 字面量 FileInstall 独占一行，供 Ahk2Exe 收录；发行包不依赖 Images 或 Docs。
        if (!RmtThankImageValid(tempPath, minWidth, minHeight)) {
            try {
                dir := RmtPaths.Parent(tempPath)
                if (!DirExist(dir))
                    DirCreate(dir)
                switch id {
                    case "boxstudy":
                        FileInstall "Images\Avatars\Contributors\boxstudy.jpg", tempPath, 1
                    case "burakceliks":
                        FileInstall "Images\Avatars\Contributors\burakceliks.png", tempPath, 1
                    case "gushulily":
                        FileInstall "Images\Avatars\Contributors\gushulily.jpg", tempPath, 1
                    case "mywen35-beep":
                        FileInstall "Images\Avatars\Contributors\mywen35-beep.jpg", tempPath, 1
                    case "olekeep":
                        FileInstall "Images\Avatars\Contributors\olekeep.png", tempPath, 1
                    case "sovaedv776":
                        FileInstall "Images\Avatars\Contributors\sovaedv776.png", tempPath, 1
                    case "t8numen":
                        FileInstall "Images\Avatars\Contributors\t8numen.jpg", tempPath, 1
                    case "yun":
                        FileInstall "Images\Avatars\Contributors\yun.jpg", tempPath, 1
                    case "zclucas":
                        FileInstall "Images\Avatars\Contributors\zclucas.jpg", tempPath, 1
                    case "Discourse":
                        FileInstall "Images\Avatars\Projects\discourse.png", tempPath, 1
                    case "OpenCV":
                        FileInstall "Images\Avatars\Projects\opencv.png", tempPath, 1
                    case "ViGEm Bus":
                        FileInstall "Images\Avatars\Projects\vigem-bus.png", tempPath, 1
                    case "AutoHotkey v2":
                        FileInstall "Images\Avatars\Projects\autohotkey.png", tempPath, 1
                    case "ONNX Runtime":
                        FileInstall "Images\Avatars\Projects\onnxruntime.png", tempPath, 1
                    case "VIIPER":
                        FileInstall "Images\Avatars\Projects\viiper.png", tempPath, 1
                    case "usbip-win2":
                        FileInstall "Images\Avatars\Projects\usbip-win2.png", tempPath, 1
                    case "ZXing.Net":
                        FileInstall "Images\Avatars\Projects\zxing-net.png", tempPath, 1
                    case "PSD2Live / p2l-runtime":
                        FileInstall "Images\Avatars\Projects\psd2live.png", tempPath, 1
                    case "Newtonsoft.Json":
                        FileInstall "Images\Avatars\Projects\newtonsoft-json.png", tempPath, 1
                    case "Tomlyn":
                        FileInstall "Images\Avatars\Projects\tomlyn.png", tempPath, 1
                    case "ScreenCapture":
                        FileInstall "Images\Avatars\Projects\screencapture.png", tempPath, 1
                }
            }
        }
        out := RmtThankImageValid(tempPath, minWidth, minHeight) ? tempPath : RmtPaths.Avatar(files[id])
        if (!RmtThankImageValid(out, minWidth, minHeight))
            return ""
        paths[id] := out
        return RmtPaths.ImageSource(paths[id])
    }

    _FlushLinks() {
        for item in this._linkQueue
            this._Bind(item.name, item.HasOwnProp("event") ? item.event : "MouseLeftButtonUp", ObjBindMethod(this, "OnLinkClick", item.url))
        this._linkQueue := []
    }
