#Requires AutoHotkey v2.0

; Task parameters shared by macro instructions and assistant tools. Vendor-only
; fields are restricted to RMT's owned server; compatible cloud APIs stay generic.
class AiRequestPolicy {
    static IsReasoning(model) => RegExMatch(model, "i)^(?:openai/)?(?:o[134](?:-|$)|gpt-5(?:[.-]|$))")

    static Apply(payload, localRequest := false, task := "chat", optionCount := 0) {
        reasoning := !localRequest && this.IsReasoning(payload.model)
        if (!reasoning)
            payload.temperature := task == "chat" ? 0.4 : 0
        else if (payload.HasOwnProp("temperature"))
            payload.DeleteProp("temperature")
        if (!localRequest)
            return payload
        payload.chat_template_kwargs := {enable_thinking: JSON.false}
        payload.max_tokens := task == "decision" ? 2048 : 4096
        if (task == "decision") {
            payload.chat_template_kwargs.enable_thinking := JSON.true
            ids := []
            loop optionCount
                ids.Push(A_Index)
            payload.response_format := {type: "json_schema", json_schema: {name: "decision", strict: JSON.true,
                schema: {type: "object", properties: {choice: {type: "integer", enum: ids}},
                    required: ["choice"], additionalProperties: JSON.false}}}
        }
        return payload
    }

    static Content(text) {
        ; Some compatible APIs put a completed thinking block in content.
        ; Remove only a leading closed block, never arbitrary text in a translation.
        return Trim(RegExReplace(text, "is)^\s*<think>.*?</think>\s*"), " `t`r`n")
    }
}
