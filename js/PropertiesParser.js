function decodeEntities(text) {
    return String(text).replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, function (match, entity) {
        if (entity.charAt(0) === "#") {
            var hex = entity.charAt(1).toLowerCase() === "x"
            var code = parseInt(hex ? entity.slice(2) : entity.slice(1), hex ? 16 : 10)
            if (isFinite(code) && code > 0 && code <= 0xffff)
                return String.fromCharCode(code)
            return match
        }
        switch (entity) {
        case "nbsp": return " "
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default: return match
        }
    })
}

function stripHtml(text) {
    if (text === undefined || text === null)
        return ""
    var value = String(text)
    value = value.replace(/<\s*br\s*\/?\s*>/gi, "\n")
    value = value.replace(/<\s*\/\s*(p|div|h[1-6]|li|tr)\s*>/gi, "\n")
    value = value.replace(/<\s*img\b[^>]*>/gi, "")
    value = value.replace(/<[^>]*>/g, "")
    value = decodeEntities(value)
    value = value.replace(/\u00a0/g, " ")
    value = value.replace(/[ \t]+/g, " ")
    value = value.replace(/ *\n */g, "\n")
    value = value.replace(/\n{2,}/g, "\n")
    return value.trim()
}

function parseFiniteNumber(text) {
    var value = parseFloat(text)
    return isFinite(value) ? value : null
}

function parseProperties(output) {
    const lines = String(output || "").replace(/\r/g, "").split("\n")
    const parsedProperties = []

    let currentProperty = null

    for (let i = 0; i < lines.length; i++) {
        const line = lines[i]
        const trimmed = line.trim()

        if (!trimmed || trimmed.indexOf("Running with:") === 0 || trimmed.indexOf("Found user setting") === 0) {
            continue
        }

        const header = line.match(/^([A-Za-z0-9_]+)\s+-\s+(slider|color|boolean|combo|textinput|text|file|scene texture)\s*$/)
        if (header) {
            if (currentProperty && !currentProperty.skip) {
                parsedProperties.push(currentProperty)
            }

            const rawType = header[2]
            if (rawType === "text" || rawType === "file" || rawType === "scene texture") {
                currentProperty = { skip: true }
                continue
            }

            currentProperty = {
                name: header[1],
                type: rawType === "boolean" ? "bool" : rawType,
                text: "",
                value: null
            }
            continue
        }

        if (!currentProperty || currentProperty.skip) {
            continue
        }

        if (trimmed.indexOf("Text:") === 0) {
            currentProperty.text = stripHtml(trimmed.slice(5).trim())
            continue
        }

        if (trimmed.indexOf("Value:") === 0) {
            const raw = trimmed.slice(6).trim()
            if (currentProperty.type === "slider") {
                const value = parseFiniteNumber(raw)
                if (value !== null)
                    currentProperty.value = value
            } else if (currentProperty.type === "color") {
                const parts = raw.split(/[,\s]+/).filter(function (part) { return part.length > 0 })
                const values = parts.map(parseFloat)
                if ((values.length === 3 || values.length === 4) && values.every(isFinite)) {
                    if (values.length === 3)
                        values.push(1)
                    currentProperty.value = values
                }
            } else if (currentProperty.type === "bool") {
                currentProperty.value = raw === "1" || raw.toLowerCase() === "true"
            } else {
                currentProperty.value = raw
            }
            continue
        }

        if (currentProperty.type === "slider") {
            if (trimmed.indexOf("Min:") === 0) {
                const value = parseFiniteNumber(trimmed.slice(4).trim())
                if (value !== null)
                    currentProperty.min = value
            } else if (trimmed.indexOf("Max:") === 0) {
                const value = parseFiniteNumber(trimmed.slice(4).trim())
                if (value !== null)
                    currentProperty.max = value
            } else if (trimmed.indexOf("Step:") === 0) {
                const value = parseFiniteNumber(trimmed.slice(5).trim())
                if (value !== null)
                    currentProperty.step = value
            }
        } else if (currentProperty.type === "combo") {
            if (trimmed.indexOf("Values:") === 0) {
                currentProperty.options = []
            } else if (currentProperty.options && trimmed.indexOf(" = ") !== -1) {
                currentProperty.options.push(trimmed.split(" = ")[0].trim())
            }
        }
    }

    if (currentProperty && !currentProperty.skip) {
        parsedProperties.push(currentProperty)
    }

    return parsedProperties
}
