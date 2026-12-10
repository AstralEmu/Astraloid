#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Resolve the installed files of an overlay Soong module (L27).

Reads every overlay/**/Android.bp with a small Blueprint parser and derives
the device path of each file the selected module installs. It needs neither an
Android source tree, nor a build, nor a device: the installed path comes from
the module's own Android.bp properties (partition flags, init_rc, sub_dir,
filename_from_src, ...).

Usage: module-info.py <repository> <module>

Output: one tab-separated record per line.
  TYPE       Blueprint module type
  BP         repository-relative Android.bp path
  PARTITION  install partition
  INSTALL    <mode> <device path>  (one record per installed file)
  PACKAGE    Android package of an app, from its AndroidManifest.xml
  SERVICE    init service declared by the module's init_rc
  ONESHOT    1 when that init service runs once and exits
  RESTART    app, service or none
  UI         1 when the module's directory holds a ui/package.json
  REQUIRED   another module installed with this one

An unknown module exits 1 and lists the modules found in the overlay.
"""
import os
import re
import sys
import xml.etree.ElementTree as ET


class ParseError(Exception):
    pass


# Blueprint tokens: comments, strings, identifiers, integers, punctuation.
_TOKEN = re.compile(
    r"\s+"
    r"|(?P<comment>//[^\n]*)"
    r'|(?P<string>"(?:[^"\\]|\\.)*")'
    r"|(?P<ident>[A-Za-z_][A-Za-z0-9_]*)"
    r"|(?P<number>-?[0-9]+)"
    r"|(?P<punct>[{}\[\]:,+])"
    r"|(?P<other>\S)"
)


def unescape(value):
    """Decode the Blueprint string escapes used by Android.bp files."""
    body = value[1:-1]
    out = []
    i = 0
    while i < len(body):
        char = body[i]
        if char != "\\":
            out.append(char)
            i += 1
            continue
        i += 1
        if i >= len(body):
            raise ParseError("trailing backslash in a string")
        escaped = body[i]
        i += 1
        out.append({"n": "\n", "t": "\t", "r": "\r"}.get(escaped, escaped))
    return "".join(out)


def tokenize(text):
    tokens = []
    pos = 0
    while pos < len(text):
        match = _TOKEN.match(text, pos)
        if not match:
            raise ParseError("cannot tokenize near %r" % text[pos:pos + 20])
        pos = match.end()
        kind = match.lastgroup
        value = match.group()
        if kind is None or kind == "comment":
            continue
        if kind == "string":
            tokens.append(("string", unescape(value)))
        elif kind == "ident":
            tokens.append(("ident", value))
        elif kind == "number":
            tokens.append(("number", int(value)))
        elif kind == "punct":
            tokens.append(("punct", value))
        else:
            raise ParseError("unexpected token %r" % value)
    return tokens


class Parser:
    def __init__(self, tokens):
        self.tokens = tokens
        self.pos = 0

    def peek(self):
        if self.pos >= len(self.tokens):
            return None
        return self.tokens[self.pos]

    def take(self):
        token = self.peek()
        if token is None:
            raise ParseError("unexpected end of file")
        self.pos += 1
        return token

    def expect(self, kind, value=None):
        token = self.take()
        if token[0] != kind or (value is not None and token[1] != value):
            raise ParseError("expected %s %r, got %r" % (kind, value, token))
        return token[1]

    def parse_key(self):
        token = self.peek()
        if token is None or token[0] not in ("ident", "string"):
            raise ParseError("expected a property name, got %r" % (token,))
        self.take()
        return token[1]

    def parse_value(self):
        token = self.peek()
        if token is None:
            raise ParseError("unexpected end of file")
        kind, value = token
        if kind in ("string", "number"):
            self.take()
            return value
        if kind == "ident":
            self.take()
            if value == "true":
                return True
            if value == "false":
                return False
            return value
        if kind == "punct" and value == "{":
            return self.parse_map()
        if kind == "punct" and value == "[":
            return self.parse_list()
        raise ParseError("unexpected token %r" % (token,))

    def parse_concat(self):
        value = self.parse_value()
        while True:
            token = self.peek()
            if token is None or token[0] != "punct" or token[1] != "+":
                return value
            self.take()
            right = self.parse_value()
            if isinstance(value, list) and isinstance(right, list):
                value = value + right
            elif isinstance(value, str) and isinstance(right, str):
                value = value + right
            else:
                raise ParseError("cannot concatenate %r and %r" % (value, right))

    def parse_map(self):
        self.expect("punct", "{")
        result = {}
        while True:
            token = self.peek()
            if token is None:
                raise ParseError("unterminated map")
            if token[0] == "punct" and token[1] == "}":
                self.take()
                return result
            key = self.parse_key()
            self.expect("punct", ":")
            result[key] = self.parse_concat()
            token = self.peek()
            if token is not None and token[0] == "punct" and token[1] == ",":
                self.take()

    def parse_list(self):
        self.expect("punct", "[")
        result = []
        while True:
            token = self.peek()
            if token is None:
                raise ParseError("unterminated list")
            if token[0] == "punct" and token[1] == "]":
                self.take()
                return result
            result.append(self.parse_concat())
            token = self.peek()
            if token is not None and token[0] == "punct" and token[1] == ",":
                self.take()


def parse_blueprint(text):
    parser = Parser(tokenize(text))
    modules = []
    while parser.peek() is not None:
        token = parser.peek()
        if token[0] not in ("ident", "string"):
            parser.take()
            continue
        module_type = parser.take()[1]
        following = parser.peek()
        if following is not None and following[0] == "punct" and following[1] == "=":
            # A top-level variable assignment, not a module.
            parser.take()
            parser.parse_concat()
            continue
        value = parser.parse_value()
        if isinstance(value, dict):
            modules.append((module_type, value))
    return modules


def load_modules(repository):
    modules = {}
    overlay = os.path.join(repository, "overlay")
    for dirpath, dirnames, filenames in os.walk(overlay):
        dirnames.sort()
        for filename in sorted(filenames):
            if filename != "Android.bp":
                continue
            path = os.path.join(dirpath, filename)
            try:
                with open(path, encoding="utf-8") as handle:
                    parsed = parse_blueprint(handle.read())
            except (OSError, ParseError) as error:
                relative = os.path.relpath(path, repository)
                raise ParseError("cannot parse %s: %s" % (relative, error))
            for module_type, props in parsed:
                name = props.get("name")
                if isinstance(name, str) and name:
                    modules[name] = (module_type, props, path)
    return modules


def partition_of(props):
    if props.get("system_ext_specific"):
        return "system_ext"
    if (props.get("vendor_specific") or props.get("vendor")
            or props.get("soc_specific") or props.get("proprietary")):
        return "vendor"
    if props.get("product_specific") or props.get("product"):
        return "product"
    if props.get("device_specific"):
        return "odm"
    return "system"


def listify(value):
    if isinstance(value, list):
        return [item for item in value if isinstance(item, str)]
    if isinstance(value, str):
        return [value]
    return []


def app_package(props, bp_path):
    manifest = props.get("manifest")
    if not isinstance(manifest, str) or not manifest:
        manifest = "AndroidManifest.xml"
    path = os.path.join(os.path.dirname(bp_path), manifest)
    if not os.path.isfile(path):
        return None
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError:
        return None
    package = root.get("package")
    return package if package else None


def init_service(props, bp_path):
    """Return (service name, oneshot) declared by the module's init_rc."""
    binary = props.get("stem") if isinstance(props.get("stem"), str) else props.get("name")
    services = []
    for rc in listify(props.get("init_rc")):
        path = os.path.join(os.path.dirname(bp_path), rc)
        if not os.path.isfile(path):
            continue
        current = None
        current_binary = None
        oneshot = False
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                match = re.match(r"\s*service\s+(\S+)\s+(\S+)", line)
                if match:
                    if current is not None:
                        services.append((current, oneshot, current_binary))
                    current = match.group(1)
                    current_binary = match.group(2)
                    oneshot = False
                    continue
                if current is not None and re.match(r"\s*oneshot\s*(?:#.*)?$", line):
                    oneshot = True
        if current is not None:
            services.append((current, oneshot, current_binary))
    for service, oneshot, service_binary in services:
        if os.path.basename(service_binary) == binary:
            return service, oneshot
    if len(services) == 1:
        return services[0][0], services[0][1]
    return None


def installs_for(module_type, props, bp_path):
    partition = partition_of(props)
    name = props.get("name")
    stem = props.get("stem") if isinstance(props.get("stem"), str) else name
    records = []
    if module_type in ("android_app", "android_app_import"):
        # A privileged app installs under priv-app (build/soong/java/app.go:853, :1099;
        # build/soong/java/app_import.go:462); any other app under app.
        appdir = "priv-app" if props.get("privileged") else "app"
        records.append(("0644", "/%s/%s/%s/%s.apk" % (partition, appdir, stem, stem)))
    elif module_type == "runtime_resource_overlay":
        # Soong installs an RRO flat, as <partition>/overlay/<name>.apk, with an
        # optional theme subdirectory (build/soong/java/rro.go:210).
        theme = props.get("theme")
        themes = "/" + theme.strip("/") if isinstance(theme, str) and theme else ""
        records.append(("0644", "/%s/overlay%s/%s.apk" % (partition, themes, stem)))
    elif module_type == "cc_binary":
        bindir = "/%s/bin" % partition
        relative = props.get("relative_install_path")
        if isinstance(relative, str) and relative:
            bindir += "/" + relative.strip("/")
        records.append(("0755", bindir + "/" + stem))
        for rc in listify(props.get("init_rc")):
            records.append(("0644", "/%s/etc/init/%s" % (partition, os.path.basename(rc))))
    elif module_type == "java_library" and props.get("installable"):
        # An installable java_library is a jar in <partition>/framework.
        records.append(("0644", "/%s/framework/%s.jar" % (partition, stem)))
    elif module_type == "prebuilt_etc":
        sources = listify(props.get("src")) + listify(props.get("srcs"))
        filename = props.get("filename")
        if not (isinstance(filename, str) and filename):
            if props.get("filename_from_src") and sources:
                filename = os.path.basename(sources[0])
            else:
                filename = stem
        base = "/%s/etc" % partition
        sub_dir = props.get("sub_dir")
        if isinstance(sub_dir, str) and sub_dir:
            base += "/" + sub_dir.strip("/")
        records.append(("0644", base + "/" + filename))
    return records


def main(argv):
    if len(argv) != 3:
        sys.stderr.write("usage: %s <repository> <module>|--list\n" % os.path.basename(argv[0]))
        return 2
    repository, wanted = argv[1], argv[2]
    try:
        modules = load_modules(repository)
    except ParseError as error:
        sys.stderr.write("error: %s\n" % error)
        return 1
    if wanted == "--list":
        for name in sorted(modules):
            print(name)
        return 0
    if wanted not in modules:
        sys.stderr.write("error: unknown overlay module: %s\n" % wanted)
        sys.stderr.write("available modules: %s\n" % ", ".join(sorted(modules)))
        return 1

    module_type, props, bp_path = modules[wanted]
    print("TYPE\t%s" % module_type)
    print("BP\t%s" % os.path.relpath(bp_path, repository))
    print("PARTITION\t%s" % partition_of(props))
    if os.path.isfile(os.path.join(os.path.dirname(bp_path), "ui", "package.json")):
        print("UI\t1")

    for mode, path in installs_for(module_type, props, bp_path):
        print("INSTALL\t%s\t%s" % (mode, path))

    package = app_package(props, bp_path) if module_type in ("android_app", "android_app_import") else None
    if package:
        print("PACKAGE\t%s" % package)

    service = None
    oneshot = False
    if module_type == "cc_binary":
        info = init_service(props, bp_path)
        if info:
            service, oneshot = info
    if service:
        print("SERVICE\t%s" % service)
        if oneshot:
            print("ONESHOT\t1")

    if module_type in ("android_app", "android_app_import"):
        print("RESTART\tapp")
    elif service:
        print("RESTART\tservice")
    else:
        print("RESTART\tnone")

    def expand_required(owner, seen):
        _, owner_props, _ = modules[owner]
        for required in listify(owner_props.get("required")):
            if required == wanted or required in seen or required not in modules:
                continue
            seen.add(required)
            print("REQUIRED\t%s" % required)
            required_type, required_props, required_bp = modules[required]
            for mode, path in installs_for(required_type, required_props, required_bp):
                print("INSTALL\t%s\t%s" % (mode, path))
            expand_required(required, seen)

    expand_required(wanted, set())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
