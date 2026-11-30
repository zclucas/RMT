#Requires AutoHotkey v2.0

class BrowserElementValue {
    ; 只读取当前拾取页的元数据，不改值、不触发点击。
    static Describe(selector, selectorType) {
        args := JSON.stringify([selector, selectorType], 0)
        profile := JSON.parse(BrowserUtil.Evaluate("
        (
            (([selector, selectorType]) => {
                try {
                    const el = selectorType === 'XPath'
                        ? document.evaluate(selector, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue
                        : document.querySelector(selector);
                    if (!el || el.nodeType !== Node.ELEMENT_NODE) throw new Error('Element not found');
                    let kind = '', subtype = '';
                    if (el.matches('input[type=checkbox],input[type=radio]') || el.hasAttribute('aria-checked') || el.hasAttribute('aria-pressed')) {
                        kind = 'state'; subtype = el.getAttribute('role') === 'switch' ? 'switch' : 'toggle';
                    } else if (el.matches('details') || el.hasAttribute('aria-expanded')) {
                        kind = 'state'; subtype = 'expand';
                    } else if (el.matches('option') || el.hasAttribute('aria-selected')) {
                        kind = 'state'; subtype = 'selection';
                    } else if (el.matches('select')) {
                        kind = 'value'; subtype = 'index';
                    } else if (el.matches('input[type=range]')) {
                        kind = 'value'; subtype = 'ratio';
                    } else if (el.matches('input[type=number]')) {
                        kind = 'value'; subtype = 'number';
                    } else if (el.isContentEditable || el.matches('textarea,input:not([type=file]):not([type=button]):not([type=submit]):not([type=reset]):not([type=hidden]):not([type=image])')) {
                        kind = 'text';
                    }
                    const name = el.getAttribute('aria-label') || el.labels?.[0]?.textContent || el.getAttribute('placeholder') || el.getAttribute('title') || '';
                    return JSON.stringify({selector, selectorType, kind, subtype, tag: el.tagName.toLowerCase(),
                        type: el.getAttribute('role') || el.getAttribute('type') || '', name: name.replace(/\s+/g, ' ').trim().slice(0, 80),
                        disabled: el.matches(':disabled') || Boolean(el.closest('[inert]')) || el.getAttribute('aria-disabled') === 'true',
                        readonly: Boolean(el.readOnly) || el.getAttribute('aria-readonly') === 'true'});
                } catch (error) {
                    return JSON.stringify({error: String(error.message)});
                }
            })
        )" "(" args ")"))
        if (!(profile is Map) || profile.Has("error"))
            throw Error(profile is Map ? profile["error"] : GetLang("无法读取网页元素信息。"))
        return profile
    }
    static Write(selector, selectorType, kind, value, legacyAction := "") {
        detectedKind := this.Describe(selector, selectorType)["kind"]
        if (detectedKind != "")
            kind := detectedKind
        kind := WindowControl.Choice(kind, ["text", "state", "value"], "值类型")
        args := JSON.stringify([selector, selectorType, kind, String(value), legacyAction], 0)
        result := JSON.parse(BrowserUtil.Evaluate("
        (
            (([selector, type, kind, value, legacy]) => {
                try {
                    const el = type === 'XPath'
                        ? document.evaluate(selector, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue
                        : document.querySelector(selector);
                    if (!el || el.nodeType !== Node.ELEMENT_NODE) throw new Error('Element not found');
                    if (el.matches(':disabled') || el.closest('[inert]') || el.getAttribute('aria-disabled') === 'true')
                        throw new Error('Element is disabled');
                    if (el.readOnly || el.getAttribute('aria-readonly') === 'true') throw new Error('Element is read-only');
                    const notify = target => {
                        target.dispatchEvent(new Event('input', {bubbles: true}));
                        target.dispatchEvent(new Event('change', {bubbles: true}));
                    };
                    const setValue = text => {
                        const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
                        Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, text);
                        notify(el);
                    };
                    if (kind === 'text') {
                        if (el.isContentEditable) {
                            el.textContent = legacy === '追加文本' ? el.textContent + value : value;
                            notify(el);
                        } else if (el.matches('textarea,input') && !el.matches('input[type=checkbox],input[type=radio],input[type=range],input[type=number],input[type=file],input[type=button],input[type=submit],input[type=reset],input[type=hidden],input[type=image]')) {
                            setValue(legacy === '追加文本' ? el.value + value : value);
                        } else throw new Error('Target does not support text values');
                    } else if (kind === 'state') {
                        if (!/^[01]$/.test(value.trim())) throw new Error('State must be 0 or 1');
                        const desired = Number(value);
                        if (el.matches('input[type=checkbox],input[type=radio]')) {
                            if (el.type === 'radio' && !desired) throw new Error('A radio button cannot be unchecked directly');
                            if (el.indeterminate) el.indeterminate = false;
                            if (Number(el.checked) !== desired) el.click();
                            if (Number(el.checked) !== desired) throw new Error('Target rejected the state');
                        } else if (el.matches('details')) {
                            el.open = Boolean(desired);
                        } else if (el.matches('option')) {
                            if (el.disabled) throw new Error('Option is disabled');
                            el.selected = Boolean(desired);
                            const select = el.closest('select');
                            if (select) notify(select);
                        } else {
                            const attr = ['aria-checked','aria-pressed','aria-expanded','aria-selected'].find(name => el.hasAttribute(name));
                            if (!attr) throw new Error('Target does not support state values');
                            if (Number(el.getAttribute(attr) === 'true') !== desired || el.getAttribute(attr) === 'mixed') el.click();
                            if (el.getAttribute(attr) !== (desired ? 'true' : 'false')) throw new Error('Target rejected the state');
                        }
                    } else if (el.matches('select')) {
                        const index = legacy === '选择下拉' ? Array.from(el.options).findIndex(option => option.value === value) + 1 : Number(value);
                        if (!value.trim() && legacy !== '选择下拉') throw new Error('Option index must be 1 or greater');
                        if (!Number.isInteger(index) || index < 1 || index > el.options.length) throw new Error('Option index is out of range');
                        const option = el.options[index - 1];
                        if (option.disabled || option.closest('optgroup[disabled]')) throw new Error('Option is disabled');
                        Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'selectedIndex').set.call(el, index - 1);
                        notify(el);
                    } else {
                        const number = Number(value);
                        if (!value.trim() || !Number.isFinite(number)) throw new Error('Value must be a finite number');
                        if (el.matches('input[type=range]')) {
                            if (number < 0 || number > 1) throw new Error('Range ratio must be between 0 and 1');
                            const low = el.min === '' ? 0 : Number(el.min), high = el.max === '' ? 100 : Number(el.max);
                            setValue(String(low + (high - low) * number));
                        } else if (el.matches('input[type=number]')) {
                            if ((el.min !== '' && number < Number(el.min)) || (el.max !== '' && number > Number(el.max)))
                                throw new Error('Value is out of range');
                            setValue(String(number));
                        } else throw new Error('Target does not support numeric values');
                    }
                    return JSON.stringify({ok: true});
                } catch (error) {
                    return JSON.stringify({error: String(error.message)});
                }
            })
        )" "(" args ")"))
        if (!(result is Map) || !result.Get("ok", false))
            throw Error(result is Map ? result.Get("error", GetLang("写入元素值失败。")) : GetLang("写入元素值失败。"))
        return true
    }
}
