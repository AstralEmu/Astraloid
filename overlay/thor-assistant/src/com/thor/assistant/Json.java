// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Strict JSON reader of the config packs (tk-98547f). Thor Assistant is built
 * by Soong without a third-party parser and its logic is host-tested with a
 * plain JDK, so the documents a pack carries are read here: objects, arrays,
 * strings, numbers, booleans and null, and nothing else. A malformed document
 * is refused with its offset instead of being guessed at.
 */
final class Json {

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    private static final int MAX_DEPTH = 64;

    private Json() { }

    /** Parses one JSON value; trailing non-space characters are an error. */
    static Object parse(String text) throws Invalid {
        Reader reader = new Reader(text);
        Object value = reader.value(0);
        reader.space();
        if (!reader.done()) throw reader.error("trailing characters");
        return value;
    }

    private static final class Reader {
        private final String text;
        private int at;

        Reader(String text) { this.text = text; }

        boolean done() { return at == text.length(); }

        Invalid error(String what) {
            return new Invalid(what + " at offset " + at);
        }

        void space() {
            while (at < text.length()) {
                char c = text.charAt(at);
                if (c != ' ' && c != '\t' && c != '\n' && c != '\r') return;
                at++;
            }
        }

        Object value(int depth) throws Invalid {
            if (depth > MAX_DEPTH) throw error("nesting too deep");
            space();
            if (done()) throw error("unexpected end of document");
            char c = text.charAt(at);
            switch (c) {
                case '{': return object(depth);
                case '[': return array(depth);
                case '"': return string();
                case 't': literal("true"); return Boolean.TRUE;
                case 'f': literal("false"); return Boolean.FALSE;
                case 'n': literal("null"); return null;
                default:
                    if (c == '-' || (c >= '0' && c <= '9')) return number();
                    throw error("unexpected character " + c);
            }
        }

        private void literal(String word) throws Invalid {
            if (!text.startsWith(word, at)) throw error("expected " + word);
            at += word.length();
        }

        private Map<String, Object> object(int depth) throws Invalid {
            Map<String, Object> map = new LinkedHashMap<>();
            at++; // {
            space();
            if (!done() && text.charAt(at) == '}') { at++; return map; }
            while (true) {
                space();
                if (done() || text.charAt(at) != '"') throw error("object key expected");
                String key = string();
                if (map.containsKey(key)) throw error("duplicate key " + key);
                space();
                if (done() || text.charAt(at) != ':') throw error("colon expected");
                at++;
                map.put(key, value(depth + 1));
                space();
                if (done()) throw error("unterminated object");
                char c = text.charAt(at++);
                if (c == '}') return map;
                if (c != ',') throw error("comma or } expected");
            }
        }

        private List<Object> array(int depth) throws Invalid {
            List<Object> list = new ArrayList<>();
            at++; // [
            space();
            if (!done() && text.charAt(at) == ']') { at++; return list; }
            while (true) {
                list.add(value(depth + 1));
                space();
                if (done()) throw error("unterminated array");
                char c = text.charAt(at++);
                if (c == ']') return list;
                if (c != ',') throw error("comma or ] expected");
            }
        }

        private String string() throws Invalid {
            StringBuilder sb = new StringBuilder();
            at++; // opening quote
            while (true) {
                if (done()) throw error("unterminated string");
                char c = text.charAt(at++);
                if (c == '"') return sb.toString();
                if (c < 0x20) throw error("control character in string");
                if (c != '\\') { sb.append(c); continue; }
                if (done()) throw error("unterminated escape");
                char e = text.charAt(at++);
                switch (e) {
                    case '"': sb.append('"'); break;
                    case '\\': sb.append('\\'); break;
                    case '/': sb.append('/'); break;
                    case 'b': sb.append('\b'); break;
                    case 'f': sb.append('\f'); break;
                    case 'n': sb.append('\n'); break;
                    case 'r': sb.append('\r'); break;
                    case 't': sb.append('\t'); break;
                    case 'u':
                        if (at + 4 > text.length()) throw error("truncated \\u escape");
                        int code = 0;
                        for (int k = 0; k < 4; k++) {
                            int digit = Character.digit(text.charAt(at++), 16);
                            if (digit < 0) throw error("invalid \\u escape");
                            code = (code << 4) | digit;
                        }
                        sb.append((char) code);
                        break;
                    default:
                        throw error("invalid escape \\" + e);
                }
            }
        }

        private Object number() throws Invalid {
            int start = at;
            if (text.charAt(at) == '-') at++;
            int digits = 0;
            while (at < text.length() && Character.isDigit(text.charAt(at))) { at++; digits++; }
            if (digits == 0) throw error("invalid number");
            boolean integral = true;
            if (at < text.length() && text.charAt(at) == '.') {
                integral = false;
                at++;
                digits = 0;
                while (at < text.length() && Character.isDigit(text.charAt(at))) { at++; digits++; }
                if (digits == 0) throw error("invalid fraction");
            }
            if (at < text.length() && (text.charAt(at) == 'e' || text.charAt(at) == 'E')) {
                integral = false;
                at++;
                if (at < text.length() && (text.charAt(at) == '+' || text.charAt(at) == '-')) at++;
                digits = 0;
                while (at < text.length() && Character.isDigit(text.charAt(at))) { at++; digits++; }
                if (digits == 0) throw error("invalid exponent");
            }
            String token = text.substring(start, at);
            try {
                return integral ? (Object) Long.valueOf(token) : (Object) Double.valueOf(token);
            } catch (NumberFormatException e) {
                throw error("number out of range: " + token);
            }
        }
    }
}
