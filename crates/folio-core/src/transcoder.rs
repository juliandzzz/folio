use std::borrow::Cow;
use unicode_normalization::UnicodeNormalization;
use memchr::memchr;

include!(concat!(env!("OUT_DIR"), "/transcoder_tables.rs"));

/// Parses a TeX accent and base string from inside a `{\...}` token.
///
/// Returns `(accent_char, rest_str)`.
fn parse_accent_and_base(inner: &str) -> Option<(char, &str)> {
    let mut chars = inner.chars();
    let accent_char = chars.next()?;

    if !TEX_ACCENT_TO_COMBINING.contains_key(&accent_char) {
        return None;
    }

    let mut rest = &inner[accent_char.len_utf8()..];

    // If accent_char is alphabetic (e.g. 'v', 'c', 'd', 'b', 'k', 'r', 'u', 'H'),
    // TeX syntax requires a space, backslash, or brace delimiter.
    if accent_char.is_ascii_alphabetic() {
        if rest.starts_with(' ') {
            rest = &rest[1..];
        } else if !rest.starts_with('\\') && !rest.starts_with('{') {
            return None;
        }
    } else if rest.starts_with(' ') {
        rest = &rest[1..];
    }

    // Strip single-level braces if present, e.g. "{a}" -> "a"
    if rest.starts_with('{') && rest.ends_with('}') && rest.len() >= 2 {
        rest = &rest[1..rest.len() - 1];
    }

    Some((accent_char, rest))
}

/// Attempts to combine a TeX accent character and base string into a single precomposed Unicode character.
fn try_compose_accent(accent_char: char, rest: &str) -> Option<String> {
    let combining = *TEX_ACCENT_TO_COMBINING.get(&accent_char)?;

    // Handle dotless i and j (\i, \j)
    let is_below_accent = matches!(accent_char, 'c' | 'd' | 'b' | 'k');
    let base_str = if (rest == "\\i" || rest == "\\j") && !is_below_accent {
        if rest == "\\i" { "i" } else { "j" }
    } else {
        rest
    };

    let mut base_chars = base_str.chars();
    let base_char = base_chars.next()?;
    if base_chars.next().is_some() {
        return None;
    }

    let mut candidate = String::with_capacity(8);
    candidate.push(base_char);
    candidate.push(combining);

    let normalized: String = candidate.nfc().collect();
    if normalized.chars().count() == 1 {
        Some(normalized)
    } else {
        None
    }
}

/// Attempts to decompose an accented Unicode character into base ASCII letter + TeX accent sequence.
fn try_decompose_to_tex(ch: char) -> Option<String> {
    let mut nfd = ch.nfd();
    let base = nfd.next()?;
    let accent = nfd.next()?;
    if nfd.next().is_some() {
        return None;
    }

    if !base.is_ascii_alphabetic() {
        return None;
    }

    let tex_accent = *COMBINING_TO_TEX_ACCENT.get(&accent)?;

    let is_below_accent = matches!(tex_accent, "c " | "d " | "b " | "k ");
    let base_str = if (base == 'i' || base == 'j') && !is_below_accent {
        if base == 'i' { "\\i" } else { "\\j" }
    } else {
        match base {
            'a'..='z' | 'A'..='Z' => {
                return Some(format!("{{\\{}{}}}", tex_accent, base));
            }
            _ => return None,
        }
    };

    Some(format!("{{\\{}{}}}", tex_accent, base_str))
}

/// Transcodes TeX-encoded strings (e.g. `Schr{\"o}dinger` or `{\v S}`) into Unicode.
///
/// Returns `Cow::Borrowed` when no conversion occurs (zero allocation).
pub fn tex_to_unicode(input: &str) -> Cow<'_, str> {
    if !input.as_bytes().contains(&b'{') {
        return Cow::Borrowed(input);
    }

    let mut output = String::new();
    let mut cursor = 0;
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut modified = false;

    while cursor < len {
        if bytes[cursor] == b'{' {
            if let Some(close_rel) = memchr(b'}', &bytes[cursor..]) {
                let close_idx = cursor + close_rel;
                let slice = &input[cursor..=close_idx];

                // 1. Direct phf lookup in TEX_TO_ROMAN
                if let Some(&replacement) = TEX_TO_ROMAN.get(slice) {
                    if !modified {
                        output.reserve(input.len());
                        output.push_str(&input[..cursor]);
                        modified = true;
                    }
                    output.push_str(replacement);
                    cursor = close_idx + 1;
                    continue;
                }

                // 2. Dynamic TeX accent sequence (e.g. {\v S}, {\"a}, {\' e}, {\'\i})
                if slice.starts_with("{\\") && slice.len() >= 4 {
                    let inner = &slice[2..slice.len() - 1];
                    if let Some((accent_char, rest)) = parse_accent_and_base(inner) {
                        if let Some(composed) = try_compose_accent(accent_char, rest) {
                            if !modified {
                                output.reserve(input.len());
                                output.push_str(&input[..cursor]);
                                modified = true;
                            }
                            output.push_str(&composed);
                            cursor = close_idx + 1;
                            continue;
                        }
                    }
                }
            }
        }

        let ch = input[cursor..].chars().next().unwrap();
        if modified {
            output.push(ch);
        }
        cursor += ch.len_utf8();
    }

    if modified {
        Cow::Owned(output)
    } else {
        Cow::Borrowed(input)
    }
}

/// Transcodes Unicode strings into TeX escaped sequences.
///
/// Returns `Cow::Borrowed` when the input is pure ASCII (zero allocation).
pub fn unicode_to_tex(input: &str) -> Cow<'_, str> {
    if input.is_ascii() {
        return Cow::Borrowed(input);
    }

    let nfc_input: Cow<str> = if unicode_normalization::is_nfc(input) {
        Cow::Borrowed(input)
    } else {
        Cow::Owned(input.nfc().collect())
    };

    let mut output = String::with_capacity(nfc_input.len() + 16);
    let mut buf = [0u8; 4];

    for ch in nfc_input.chars() {
        if ch.is_ascii() {
            output.push(ch);
            continue;
        }

        let ch_str = ch.encode_utf8(&mut buf);

        // 1. Direct lookup in ROMAN_TO_TEX (covers Roman to TeX and One-Way Conversions)
        if let Some(&tex_replacement) = ROMAN_TO_TEX.get(ch_str) {
            output.push_str(tex_replacement);
            continue;
        }

        // 2. Try NFD decomposition to base letter + combining accent
        if let Some(tex_composed) = try_decompose_to_tex(ch) {
            output.push_str(&tex_composed);
        } else {
            output.push(ch);
        }
    }

    Cow::Owned(output)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_zero_allocation_borrowed() {
        let ascii = "Simple ASCII string without any TeX sequences.";
        match tex_to_unicode(ascii) {
            Cow::Borrowed(b) => assert_eq!(b, ascii),
            Cow::Owned(_) => panic!("Expected zero-allocation Cow::Borrowed for plain ASCII"),
        }

        match unicode_to_tex(ascii) {
            Cow::Borrowed(b) => assert_eq!(b, ascii),
            Cow::Owned(_) => panic!("Expected zero-allocation Cow::Borrowed for plain ASCII"),
        }

        let braces_unrelated = "A string with {unrelated} braces.";
        match tex_to_unicode(braces_unrelated) {
            Cow::Borrowed(b) => assert_eq!(b, braces_unrelated),
            Cow::Owned(_) => panic!("Expected zero-allocation Cow::Borrowed when no conversion occurs"),
        }
    }

    #[test]
    fn test_tex_to_unicode_direct_plist() {
        assert_eq!(tex_to_unicode("Schr{\\\"o}dinger"), "Schrödinger");
        assert_eq!(tex_to_unicode("{\\\"a}"), "ä");
        assert_eq!(tex_to_unicode("{\\'E}"), "É");
        assert_eq!(tex_to_unicode("{\\c c}"), "ç");
        assert_eq!(tex_to_unicode("{\\cc}"), "ç");
        assert_eq!(tex_to_unicode("{\\ss}"), "ß");
        assert_eq!(tex_to_unicode("{\\AA}"), "Å");
        assert_eq!(tex_to_unicode("{\\AE}"), "Æ");
        assert_eq!(tex_to_unicode("{\\oe}"), "œ");
        assert_eq!(tex_to_unicode("{\\O}"), "Ø");
        assert_eq!(tex_to_unicode("{\\L}"), "Ł");
        assert_eq!(tex_to_unicode("{\\l}"), "ł");
        assert_eq!(tex_to_unicode("{\\copyright}"), "©");
        assert_eq!(tex_to_unicode("{\\textregistered}"), "®");
        assert_eq!(tex_to_unicode("{\\texttrademark}"), "™");
        assert_eq!(tex_to_unicode("{\\ldots}"), "…");
        assert_eq!(tex_to_unicode("{!'}"), "¡");
        assert_eq!(tex_to_unicode("{\\`\\i}"), "ì");
        assert_eq!(tex_to_unicode("{\\'\\i}"), "í");
        assert_eq!(tex_to_unicode("{\\^\\i}"), "î");
        assert_eq!(tex_to_unicode("{\\\"\\i}"), "ï");
        assert_eq!(tex_to_unicode("{\\=\\i}"), "ī");
    }

    #[test]
    fn test_dynamic_accent_composition() {
        // Caron on S (Š is not explicitly in TeX to Roman plist table)
        assert_eq!(tex_to_unicode("{\\v S}"), "Š");
        // Dot below T
        assert_eq!(tex_to_unicode("{\\d T}"), "Ṭ");
        // Space variations
        assert_eq!(tex_to_unicode("{\\' e}"), "é");
        assert_eq!(tex_to_unicode("{\\\" u}"), "ü");
    }

    #[test]
    fn test_unicode_to_tex_direct_and_oneway() {
        assert_eq!(unicode_to_tex("ä"), "{\\\"a}");
        assert_eq!(unicode_to_tex("É"), "{\\'E}");
        assert_eq!(unicode_to_tex("ç"), "{\\c c}");
        assert_eq!(unicode_to_tex("ß"), "{\\ss}");
        assert_eq!(unicode_to_tex("…"), "{\\ldots}");

        // One-Way Conversions
        assert_eq!(unicode_to_tex("–"), "--");
        assert_eq!(unicode_to_tex("—"), "---");
        assert_eq!(unicode_to_tex("‘"), "`");
        assert_eq!(unicode_to_tex("’"), "'");
        assert_eq!(unicode_to_tex("“"), "``");
        assert_eq!(unicode_to_tex("”"), "''");
        assert_eq!(unicode_to_tex("•"), "*");
        assert_eq!(unicode_to_tex("ﬀ"), "ff");
        assert_eq!(unicode_to_tex("ﬁ"), "fi");
        assert_eq!(unicode_to_tex("ﬂ"), "fl");
        assert_eq!(unicode_to_tex("ﬃ"), "ffi");
        assert_eq!(unicode_to_tex("ﬄ"), "ffl");
        assert_eq!(unicode_to_tex("\u{00A0}"), " ");
        assert_eq!(unicode_to_tex("\u{00AD}"), "-");
        assert_eq!(unicode_to_tex("°"), "$\\,^{\\circ}$");
        assert_eq!(unicode_to_tex("±"), "$\\pm$");
    }

    #[test]
    fn test_round_trip_all_roman_to_tex() {
        // Every single entry in Roman to TeX must round-trip correctly
        for (&roman, &tex) in ROMAN_TO_TEX.entries() {
            // Only test reversible entries (exclude One-Way conversions)
            if TEX_TO_ROMAN.contains_key(tex) {
                let to_tex = unicode_to_tex(roman);
                let back_to_roman = tex_to_unicode(&to_tex);
                assert_eq!(back_to_roman, roman, "Failed round-trip for roman '{}' via '{}'", roman, to_tex);
            }
        }
    }

    #[test]
    fn test_sentence_with_mixed_tex() {
        let tex_input = "The paper by Schr{\\\"o}dinger and Erd{\\H o}s on {\\aa}ngstr{\\\"o}m measurements {\\ldots}";
        let expected = "The paper by Schrödinger and Erdős on ångström measurements …";
        assert_eq!(tex_to_unicode(tex_input), expected);
    }

    #[test]
    fn test_all_87_tex_to_roman_entries() {
        assert_eq!(TEX_TO_ROMAN.len(), 87);
        for (&tex, &expected_roman) in TEX_TO_ROMAN.entries() {
            let actual = tex_to_unicode(tex);
            assert_eq!(actual, expected_roman, "Failed conversion for TeX sequence: {}", tex);
        }
    }

    #[test]
    fn test_all_104_roman_to_tex_entries() {
        assert_eq!(ROMAN_TO_TEX.len(), 104);
        for (&roman, &expected_tex) in ROMAN_TO_TEX.entries() {
            let actual = unicode_to_tex(roman);
            assert_eq!(actual, expected_tex, "Failed conversion for Roman string: {}", roman);
        }
    }

    #[test]
    fn test_malformed_and_edge_cases() {
        // Empty string
        assert_eq!(tex_to_unicode(""), "");
        assert_eq!(unicode_to_tex(""), "");

        // Unclosed brace
        assert_eq!(tex_to_unicode("{\\\"a"), "{\\\"a");
        assert_eq!(tex_to_unicode("Hello {world"), "Hello {world");

        // Empty braces
        assert_eq!(tex_to_unicode("{}"), "{}");

        // Unrecognized sequence
        assert_eq!(tex_to_unicode("{\\unknown}"), "{\\unknown}");
    }

    #[test]
    fn test_real_world_bibliography_bib_loading() {
        if let Ok(content) = std::env::var("FOLIO_TEST_BIB").and_then(|p| std::fs::read_to_string(p).map_err(|_| std::env::VarError::NotPresent)) {
            let entry_count_before = content.lines().filter(|l| l.trim_start().starts_with('@')).count();
            assert!(entry_count_before >= 1390, "Expected at least 1390 entries in bibliography.bib");

            let start = std::time::Instant::now();
            let detexed = tex_to_unicode(&content);
            let duration = start.elapsed();

            let entry_count_after = detexed.lines().filter(|l| l.trim_start().starts_with('@')).count();
            assert_eq!(entry_count_before, entry_count_after, "Entry count must match with zero data loss");
            assert!(detexed.len() > 1_000_000);
            println!("Transcoded 3.8MB bibliography ({} entries) in {:?}", entry_count_after, duration);
        }
    }
}
