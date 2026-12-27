class XAMLElement {
    static ComboItemDecorator := 0
    __New(tag, textContent := "") {
        this._Tag := tag
        this._Props := Map()
        this._RawProps := Map()
        this._Children := []
        this._TextContent := textContent
        this._Parent := ""
        this._Defaults := Map()
        this._TrackCaller()
    }

    _TrackCaller(depth := -2) {
        if (IsSet(XAML_ENABLE_TRACING) && XAML_ENABLE_TRACING) {
            try {
                err := Error("", depth)
                SplitPath err.File, &outFile
                this._AhkFile := outFile
                this._AhkLine := err.Line
            } catch {
                this._AhkFile := ""
                this._AhkLine := ""
            }
        } else {
            this._AhkFile := ""
            this._AhkLine := ""
        }
    }

    ; Sets default properties for a specific tag within this element's scope.
    ; Children added to this element (or its descendants) will inherit these cascading properties.
    SetDefaults(tag, propsObj) {
        this._Defaults[tag] := propsObj
        return this
    }

    ; Instantly apply a map or object of properties to this specific element.
    ; Resolves shorthands: {W: 120, Fg: "White", Bold: true} → {Width: 120, Foreground: "White", FontWeight: "Bold"}
    Apply(propsObj) {
        this._TrackCaller()
        for k, v in (Type(propsObj) == "Map" ? propsObj : propsObj.OwnProps()) {
            ; Check zero-param shorthands (Bold: true, Wrap: true, Center: true, etc.)
            if (XAMLElement._ZeroParamAliases.Has(k) && v == true) {
                for pk, pv in XAMLElement._ZeroParamAliases[k]
                    this._Props[pk] := pv
                continue
            }
            ; Resolve alias
            resolved := this._ResolveAlias(k)
            propName := StrReplace(resolved, "_", ".")
            this._Props[propName] := v
        }
        return this
    }

    ; Define a named template at the root level so it can be reused anywhere
    DefineTemplate(name, templateObjOrFunc) {
        root := this
        while root._Parent
            root := root._Parent
        
        if !root.HasProp("_Templates")
            root._Templates := Map()
            
        root._Templates[name] := templateObjOrFunc
        return this
    }

    ; Apply a template. Can be a string (named template), an object of properties, or a callback function.
    Use(template) {
        this._TrackCaller()
        if (Type(template) == "String") {
            root := this
            while root._Parent
                root := root._Parent
                
            if (root.HasProp("_Templates") && root._Templates.Has(template)) {
                template := root._Templates[template]
            } else {
                throw Error("Template not found: " template)
            }
        }
        
        if HasMethod(template) {
            template(this)
        } else {
            this.Apply(template)
        }
        return this
    }

    ; Add a child element and return the child for chaining.
    ; Second parameter can be:
    ;   - A string (text content)
    ;   - A Map or Object of properties: Add("Button", {Name: "Btn", W: 120, Bg: "Red"})
    Add(tag, propsOrText := "") {
        child := XAMLElement(tag, Type(propsOrText) == "String" ? propsOrText : "")
        child._TrackCaller()
        child._Parent := this
        
        ; Collect inheritance path (from Root down to this node)
        parents := []
        curr := this
        while curr {
            parents.InsertAt(1, curr)
            curr := curr._Parent
        }
        
        ; Apply defaults top-down (CSS-style cascading)
        for p in parents {
            if p._Defaults.Has(tag) {
                defObj := p._Defaults[tag]
                if (defObj == "" || defObj == false) {
                    child._Props.Clear() ; Firewall: reset accumulated defaults
                } else {
                    for k, v in (Type(defObj) == "Map" ? defObj : defObj.OwnProps()) {
                        propName := StrReplace(k, "_", ".")
                        child._Props[propName] := v
                    }
                }
            }
        }
        
        this._Children.Push(child)

        ; Apply object properties if provided
        if (Type(propsOrText) != "String" && propsOrText != "") {
            child.Apply(propsOrText)
        }

        return child
    }

    ; Navigate back to the parent element
    Parent() {
        return this._Parent
    }

    ; Walk the parent chain to find the owning XAML_GUI instance (if any).
    ; Returns the XAML_GUI or "" if the element is not attached to one.
    _FindApp() {
        root := this
        while root._Parent
            root := root._Parent
        return root.HasOwnProp("_App") ? root._App : ""
    }

    ; Find a descendant element by its Name or x:Name
    Find(name) {
        if (this._Props.Has("Name") && this._Props["Name"] == name)
            return this
        if (this._Props.Has("x:Name") && this._Props["x:Name"] == name)
            return this
            
        for child in this._Children {
            if (found := child.Find(name))
                return found
        }
        return ""
    }

    ; ==========================================
    ; SHORTHAND ALIASES — friendly mappings for
    ; common WPF properties. Works in chaining,
    ; object-style Add(), Apply(), and AXML.
    ; ==========================================
    static _Aliases := Map(
        ; Layout shorthands (AHK2 Gui style)
        "W", "Width",
        "H", "Height",
        "HAlign", "HorizontalAlignment",
        "VAlign", "VerticalAlignment",
        "HContentAlign", "HorizontalContentAlignment",
        "VContentAlign", "VerticalContentAlignment",
        ; Color shorthands
        "Fg", "Foreground",
        "Bg", "Background",
        "Colour", "Foreground",
        "BgColour", "Background",
        "Color", "Foreground",
        "BgColor", "Background",
        "BorderColor", "BorderBrush",
        ; Spacing shorthands
        "Pad", "Padding",
        "M", "Margin",
        ; Typography shorthands
        "Size", "FontSize",
        "Weight", "FontWeight",
        "Family", "FontFamily",
        ; Visibility
        "Show", "Visibility",
        "Hidden", "Visibility",
        ; Border
        "Radius", "CornerRadius",
        "Border", "BorderThickness"
    )

    ; Zero-param shorthands — calling .Bold() sets FontWeight="Bold", etc.
    static _ZeroParamAliases := Map(
        "Bold", Map("FontWeight", "Bold"),
        "Italic", Map("FontStyle", "Italic"),
        "Wrap", Map("TextWrapping", "Wrap"),
        "NoWrap", Map("TextWrapping", "NoWrap"),
        "Center", Map("HorizontalAlignment", "Center"),
        "Left", Map("HorizontalAlignment", "Left"),
        "Right", Map("HorizontalAlignment", "Right"),
        "Stretch", Map("HorizontalAlignment", "Stretch"),
        "Top", Map("VerticalAlignment", "Top"),
        "Bottom", Map("VerticalAlignment", "Bottom"),
        "VCenter", Map("VerticalAlignment", "Center"),
        "Collapsed", Map("Visibility", "Collapsed"),
        "Clip", Map("ClipToBounds", "True"),
        "Mono", Map("FontFamily", "Cascadia Code, Consolas, Courier New")
    )

    ; Resolve a property name through the alias table.
    ; Also handles tag-aware aliases like Text → Content on Buttons.
    _ResolveAlias(name) {
        ; Check alias table first
        if (XAMLElement._Aliases.Has(name))
            return XAMLElement._Aliases[name]

        ; Tag-aware: Text() on non-TextBlock elements → Content
        if (name == "Text" && this._Tag != "TextBlock" && this._Tag != "Run" && this._Tag != "TextBox")
            return "Content"

        return name
    }

    ; Intercept unknown methods to dynamically set properties
    __Call(name, params) {
        this._TrackCaller()

        ; Check zero-param shorthands first (Bold, Italic, Wrap, Center, etc.)
        if (params.Length == 0 && XAMLElement._ZeroParamAliases.Has(name)) {
            for k, v in XAMLElement._ZeroParamAliases[name]
                this._Props[k] := v
            return this
        }

        ; Resolve aliases
        resolvedName := this._ResolveAlias(name)

        ; Convert underscores in method names to dots (e.g. Grid_Column -> Grid.Column)
        propName := StrReplace(resolvedName, "_", ".")
        
        if (params.Length == 1) {
            val := params[1]
            
            ; Auto-detect mixed Icon and Text to prevent square rendering
            if ((resolvedName == "Text" || resolvedName == "Content") && Type(val) == "String") {
                hasIcon := false
                hasText := false
                Loop Parse, val {
                    code := Ord(A_LoopField)
                    if (code >= 0xE000 && code <= 0xF8FF)
                        hasIcon := true
                    else if (code > 32)
                        hasText := true
                }
                
                if (hasIcon && hasText) {
                    runs := ""
                    currentType := -1 ; 0 = text, 1 = icon
                    currentStr := ""
                    
                    Flush := () => (
                        currentStr != "" ? (
                            safeStr := StrReplace(currentStr, "&", "&amp;"),
                            safeStr := StrReplace(safeStr, "<", "&lt;"),
                            safeStr := StrReplace(safeStr, ">", "&gt;"),
                            safeStr := StrReplace(safeStr, '"', "&quot;"),
                            safeStr := StrReplace(safeStr, "'", "&apos;"),
                            runs .= (currentType == 1) ? '<Run FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Text="' safeStr '"/>' : '<Run Text="' safeStr '"/>',
                            currentStr := ""
                        ) : ""
                    )
                    
                    Loop Parse, val {
                        code := Ord(A_LoopField)
                        isIcon := (code >= 0xE000 && code <= 0xF8FF)
                        
                        if (code == 32) {
                            currentStr .= A_LoopField
                            continue
                        }
                        
                        if (currentType == -1)
                            currentType := isIcon
                            
                        if (isIcon != currentType) {
                            Flush()
                            currentType := isIcon
                        }
                        currentStr .= A_LoopField
                    }
                    Flush()
                    
                    if (this._Tag != "TextBlock") {
                        this._TextContent := '<TextBlock VerticalAlignment="Center" HorizontalAlignment="Center">' runs '</TextBlock>'
                    } else {
                        this._TextContent := runs
                    }
                    return this
                }
            }
            
            this._Props[propName] := val
            return this
        } else if (params.Length == 0) {
            ; For booleans without parameters, default to "True"
            this._Props[propName] := "True"
            return this
        }
        throw Error("Method " name " requires 0 or 1 parameters.")
    }

    ; Explicitly set a property if method interception isn't ideal
    SetProp(name, value) {
        this._TrackCaller()
        this._Props[name] := value
        return this
    }

    ; 写入原始标记扩展字符串（如 {Binding ...} / {DynamicResource ...}），
    ; 跳过 Text/Content 的 { 字面转义。用户文本用 .Text()/.Content() 即可，无需手动转义。
    SetMarkup(name, value) {
        this._TrackCaller()
        this._Props[name] := value
        this._RawProps[name] := true
        return this
    }

    ; ==========================================
    ; SHORTHAND BUILDERS
    ; ==========================================

    Cols(widths*) {
        cols := XAMLElement("Grid.ColumnDefinitions")
        for w in widths
            cols.Add("ColumnDefinition").Width(w)
        this._Children.InsertAt(1, cols) ; Insert layout definitions at the top
        return this
    }

    Rows(heights*) {
        rows := XAMLElement("Grid.RowDefinitions")
        for h in heights
            rows.Add("RowDefinition").Height(h)
        this._Children.InsertAt(1, rows)
        return this
    }

    ; Inject raw XAML resources into this element
    InjectResources(rawXamlString) {
        targetTag := this._Tag ".Resources"
        for child in this._Children {
            if (child._Tag == targetTag) {
                child._TextContent .= "`n" rawXamlString
                return this
            }
        }
        res := XAMLElement(targetTag)
        res._TextContent := rawXamlString
        this._Children.InsertAt(1, res)
        return this
    }

    ; 仅用于序列化后即丢弃的树。AHK 引用计数无法自行回收父子双向引用。
    ReleaseTree() {
        this._Parent := ""
        for child in this._Children
            child.ReleaseTree()
        this._Children.Length := 0
    }

    ; 一次性窗口生成字符串后不再使用构建树，即使序列化失败也解除循环引用。
    ToStringAndRelease() {
        try return this.ToString()
        finally this.ReleaseTree()
    }

    ; Generate XAML string recursively
    ToString(indent := "") {
        if (this.HasOwnProp("_BeforeSerialize"))
            this._BeforeSerialize.Call(this)
        parts := []
        this._CollectXaml(parts, indent)
        out := ""
        for p in parts
            out .= p
        return out
    }

    ; 按顺序返回直接子元素。用于「先建到临时根节点、再逐个注入已有容器」的场景
    ; （例如按需构建的 AI 侧栏：要注入到页签已有的 Grid 里，保持原有子元素顺序）。
    Children() {
        return this._Children
    }

    ; 按顺序把自身与子树写入片段数组。旧实现让每个子节点返回整棵子树的字符串、
    ; 再由父节点拼接，同一段文本会随层数被反复复制（大窗口实测几百毫秒）；
    ; 这里只在最后拼一次，复杂度从「层数 × 总长」降到「总长」。
    _CollectXaml(parts, indent) {
        if (this._Tag == "ComboBoxItem" && IsObject(XAMLElement.ComboItemDecorator))
            XAMLElement.ComboItemDecorator.Call(this)
        if (this._Tag == "Slider" && !this.HasOwnProp("_CustomStyleApplied") && (this._Props.Has("ThumbShape") || this._Props.Has("ThumbWidth") || this._Props.Has("ThumbHeight") || this._Props.Has("ThumbColor") || this._Props.Has("ThumbBg") || this._Props.Has("ThumbBackground") || this._Props.Has("TrackHeight") || this._Props.Has("TrackColor") || this._Props.Has("TrackBg") || this._Props.Has("TrackBackground"))) {
            this._CustomStyleApplied := true
            this._ApplyCustomSliderStyle()
        }

        attrStr := ""
        for k, v in this._Props {
            val := String(v)
            ; 绝大多数属性值没有需要转义的字符：先短路判断一次，
            ; 避免每个属性都跑 8 遍全串 StrReplace。
            if (InStr(val, "&") || InStr(val, "<") || InStr(val, ">") || InStr(val, '"')
                || InStr(val, "'") || InStr(val, "`r") || InStr(val, "`n"))
            {
                val := StrReplace(val, "&", "&amp;")
                val := StrReplace(val, "<", "&lt;")
                val := StrReplace(val, ">", "&gt;")
                val := StrReplace(val, '"', "&quot;")
                val := StrReplace(val, "'", "&apos;")
                val := StrReplace(val, "`r`n", "&#10;")
                val := StrReplace(val, "`n", "&#10;")
                val := StrReplace(val, "`r", "&#10;")
            }
            ; WPF 属性值以 { 开头会被当作标记扩展，字面文本需转义为 {} 前缀；
            ; 故意写的标记扩展（{Binding...} 等）经 SetMarkup 标记为 raw，跳过此转义
            if (!this._RawProps.Has(k) && (k == "Text" || k == "Content") && SubStr(val, 1, 1) == "{")
                val := "{}" val
            attrStr .= ' ' k '="' val '"'
        }

        tracker := ""
        if (this.HasProp("_AhkLine") && this._AhkLine != "") {
            filePrefix := (this.HasProp("_AhkFile") && this._AhkFile != "") ? this._AhkFile ":" : ""
            tracker := "<!-- [ahk:" filePrefix this._AhkLine "] -->"
            if (!this._Props.Has("Uid") && !this._Props.Has("x:Uid")) {
                if (!InStr(this._Tag, ".") && !RegExMatch(this._Tag, "^(ColumnDefinition|RowDefinition|.*Transform|.*Brush|.*Effect|Style|.*Setter|.*Template|.*Trigger|Storyboard|.*Animation|Run|Bold|Italic|Span|LineBreak|BeginStoryboard|GradientStop|VisualState.*|VisualTransition|Condition|.*KeyFrame)$")) {
                    attrStr .= ' Uid="ahk:' filePrefix this._AhkLine '"'
                }
            }
        }

        if (this._Children.Length == 0 && this._TextContent == "") {
            parts.Push(indent tracker "<" this._Tag attrStr " />`n")
            return
        }

        parts.Push(indent tracker "<" this._Tag attrStr ">")
        if (this._TextContent != "") {
            parts.Push(this._TextContent)
        } else {
            parts.Push("`n")
            for child in this._Children
                child._CollectXaml(parts, indent "    ")
            parts.Push(indent)
        }
        parts.Push("</" this._Tag ">`n")
    }

    _ApplyCustomSliderStyle() {
        shape := this._Props.Has("ThumbShape") ? this._Props["ThumbShape"] : "Circle"
        width := this._Props.Has("ThumbWidth") ? this._Props["ThumbWidth"] : "18"
        height := this._Props.Has("ThumbHeight") ? this._Props["ThumbHeight"] : "18"
        
        bg := "{DynamicResource Accent}"
        if this._Props.Has("ThumbColor")
            bg := this._Props["ThumbColor"]
        else if this._Props.Has("ThumbBg")
            bg := this._Props["ThumbBg"]
        else if this._Props.Has("ThumbBackground")
            bg := this._Props["ThumbBackground"]

        borderColor := "Transparent"
        if this._Props.Has("ThumbBorderColor")
            borderColor := this._Props["ThumbBorderColor"]
        else if this._Props.Has("ThumbBorderBrush")
            borderColor := this._Props["ThumbBorderBrush"]

        borderThickness := this._Props.Has("ThumbBorderThickness") ? this._Props["ThumbBorderThickness"] : "0"
        cornerRadius := this._Props.Has("ThumbCornerRadius") ? this._Props["ThumbCornerRadius"] : "1.5"
        shadow := this._Props.Has("ThumbShadow") ? (this._Props["ThumbShadow"] == "True" || this._Props["ThumbShadow"] == true) : false

        trackHeight := this._Props.Has("TrackHeight") ? this._Props["TrackHeight"] : "6"
        trackColor := this._Props.Has("TrackColor") ? this._Props["TrackColor"] : "{DynamicResource Accent}"
        
        trackBg := "{DynamicResource ControlBorder}"
        if this._Props.Has("TrackBg")
            trackBg := this._Props["TrackBg"]
        else if this._Props.Has("TrackBackground")
            trackBg := this._Props["TrackBackground"]

        ; Clean up custom properties
        customKeys := ["ThumbShape", "ThumbWidth", "ThumbHeight", "ThumbColor", "ThumbBg", "ThumbBackground", "ThumbBorderColor", "ThumbBorderBrush", "ThumbBorderThickness", "ThumbCornerRadius", "ThumbShadow", "TrackHeight", "TrackColor", "TrackBg", "TrackBackground"]
        for k in customKeys {
            if this._Props.Has(k)
                this._Props.Delete(k)
        }

        if !this._Props.Has("IsMoveToPointEnabled")
            this._Props["IsMoveToPointEnabled"] := "True"

        thumbVisual := ""
        if (shape == "Line" || shape == "Rectangle") {
            thumbVisual := '<Border Background="' bg '" BorderBrush="' borderColor '" BorderThickness="' borderThickness '" CornerRadius="' cornerRadius '" SnapsToDevicePixels="True"'
            if (shadow) {
                thumbVisual .= '><Border.Effect><DropShadowEffect BlurRadius="4" ShadowDepth="1" Opacity="0.5"/></Border.Effect></Border>'
            } else {
                thumbVisual .= ' />'
            }
        } else {
            thumbVisual := '<Ellipse Fill="' bg '" Stroke="' borderColor '" StrokeThickness="' borderThickness '"'
            if (shadow) {
                thumbVisual .= '><Ellipse.Effect><DropShadowEffect BlurRadius="5" ShadowDepth="1" Opacity="0.5"/></Ellipse.Effect></Ellipse>'
            } else {
                thumbVisual .= ' />'
            }
        }

        style := '<Style TargetType="Slider">'
        style .= '<Setter Property="FocusVisualStyle" Value="{x:Null}"/>'
        style .= '<Setter Property="Template">'
        style .= '<Setter.Value>'
        style .= '<ControlTemplate TargetType="Slider">'
        style .= '<Grid VerticalAlignment="Center" Background="Transparent">'
        style .= '<Border Height="' trackHeight '" Background="Transparent"/>'
        style .= '<Track x:Name="PART_Track">'
        style .= '<Track.DecreaseRepeatButton>'
        style .= '<RepeatButton Command="{x:Static Slider.DecreaseLarge}" Height="' trackHeight '">'
        style .= '<RepeatButton.Template>'
        style .= '<ControlTemplate TargetType="RepeatButton">'
        style .= '<Border Background="' trackColor '" CornerRadius="3"/>'
        style .= '</ControlTemplate>'
        style .= '</RepeatButton.Template>'
        style .= '</RepeatButton>'
        style .= '</Track.DecreaseRepeatButton>'
        style .= '<Track.IncreaseRepeatButton>'
        style .= '<RepeatButton Command="{x:Static Slider.IncreaseLarge}" Height="' trackHeight '">'
        style .= '<RepeatButton.Template>'
        style .= '<ControlTemplate TargetType="RepeatButton">'
        style .= '<Border Background="' trackBg '" CornerRadius="3"/>'
        style .= '</ControlTemplate>'
        style .= '</RepeatButton.Template>'
        style .= '</RepeatButton>'
        style .= '</Track.IncreaseRepeatButton>'
        style .= '<Track.Thumb>'
        style .= '<Thumb Width="' width '" Height="' height '" Cursor="Hand">'
        style .= '<Thumb.Template>'
        style .= '<ControlTemplate TargetType="Thumb">'
        style .= thumbVisual
        style .= '</ControlTemplate>'
        style .= '</Thumb.Template>'
        style .= '</Thumb>'
        style .= '</Track.Thumb>'
        style .= '</Track>'
        style .= '</Grid>'
        style .= '</ControlTemplate>'
        style .= '</Setter.Value>'
        style .= '</Setter>'
        style .= '</Style>'

        this.InjectResources(style)
    }
}

class XAML_Generator extends XAMLElement {
    __New(tag := "Grid") {
        super.__New(tag)
        this._TrackCaller()
    }

    Compile() {
        return this.ToString("")
    }
}

; ==============================================================================
; Inline Event Registration: .On() and .Track()
; These methods are defined via DefineProp to avoid __Call treating them as
; XAML property setters (since __Call catches all unknown method names).
; ==============================================================================

; Register one or more events on an element (chainable).
; Supports CSV: .On("Click,Focus", handler) and function names: .On("Click", "MyHandler")
XAMLElement.Prototype.DefineProp("On", { Call: _XAMLElement_On })
_XAMLElement_On(this, events, callback) {
    if !this.HasOwnProp("_Events")
        this._Events := []

    for evtName in StrSplit(events, ",", " ") {
        if (Trim(evtName) != "")
            this._Events.Push({ Event: Trim(evtName), Callback: callback, LimitFPS: 0, QueueLimited: false })
    }
    return this  ; chainable
}

; Set an IPC throttle limit on the most recently registered event(s).
; e.g. .On("PreviewMouseMove", "MyHandler").Limit(60)
XAMLElement.Prototype.DefineProp("Limit", { Call: _XAMLElement_Limit })
_XAMLElement_Limit(this, fps, queue := false) {
    if this.HasOwnProp("_Events") && this._Events.Length > 0 {
        idx := this._Events.Length
        lastCb := this._Events[idx].Callback
        while (idx > 0 && this._Events[idx].Callback == lastCb) {
            this._Events[idx].LimitFPS := fps
            this._Events[idx].QueueLimited := queue
            idx--
        }
    }
    return this  ; chainable
}

; Mark an element for state tracking (its value will be included in event state dumps).
XAMLElement.Prototype.DefineProp("Track", { Call: _XAMLElement_Track })
_XAMLElement_Track(this) {
    this._Tracked := true
    return this  ; chainable
}

; Register a global hotkey on an element (chainable).
; action can be:
;   - Omitted:  defaults to "Invoke" (programmatic click/toggle)
;   - A string: "Invoke", "Click", "Focus", "Blur", "Toggle"
;   - A callback: (*) => DoSomething()
; Examples:
;   .Hotkey("^+S")                         ; Ctrl+Shift+S → Invoke (click)
;   .Hotkey("^+F", "Focus")                ; Ctrl+Shift+F → Focus the element
;   .Hotkey("^+X", (*) => MsgBox("Hi"))    ; Ctrl+Shift+X → Custom callback
XAMLElement.Prototype.DefineProp("Hotkey", { Call: _XAMLElement_Hotkey })
_XAMLElement_Hotkey(this, key, action := "Invoke") {
    if !this.HasOwnProp("_Hotkeys")
        this._Hotkeys := []
    this._Hotkeys.Push({ Key: key, Action: action })
    return this  ; chainable
}
