#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Resolve the installed files of an overlay Soong module (L27).

Reads every overlay/**/Android.bp with a small Blueprint parser and derives
the device path of each file the selected module installs. It needs neither an
Android source tree, nor a build, nor a device: the installed path comes from
the module's own Android.bp properties (partition flags, init_rc, sub_dir,
filename_from_src, ...).

Usage: module-info.py <repository> <module>|--list|--with-ui|--signed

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

Token = tuple[str, str | int]
Props = dict[str, object]
Module = tuple[str, Props, str]


class ParseError(Exception):
    pass


# Blueprint tokens: comments, strings, identifiers, integers, punctuation.
_TOKEN = re.compile(
    r"\s+"
    r"|(?P<comment>//[^\n]*)"
    r'|(?P<string>"(?:[^"\\]|\\.)*")'
    r"|(?P<ident>[A-Za-z_][A-Za-z0-9_]*)"
    r"|(?P<number>-?[0-9]+)"
    r"|(?P<punct>[{}\[\]:,+=])"
    r"|(?P<other>\S)"
)


def unescape(value: str) -> str:
    """Decode the Blueprint string escapes used by Android.bp files."""
    body = value[1:-1]
    out: list[str] = []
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


def tokenize(source: str) -> list[Token]:
    tokens: list[Token] = []
    pos = 0
    while pos < len(source):
        match = _TOKEN.match(source, pos)
        # The pattern ends with \S: every position matches, so this holds for any input.
        assert match is not None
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
            raise ParseError(f"unexpected token {value!r}")
    return tokens


class Parser:
    def __init__(self, tokens: list[Token]) -> None:
        self.tokens = tokens
        self.pos = 0

    def peek(self) -> Token | None:
        if self.pos >= len(self.tokens):
            return None
        return self.tokens[self.pos]

    def take(self) -> Token:
        token = self.peek()
        if token is None:
            raise ParseError("unexpected end of file")
        self.pos += 1
        return token

    def expect(self, kind: str, value: str | None = None) -> str | int:
        token = self.take()
        if token[0] != kind or (value is not None and token[1] != value):
            raise ParseError(f"expected {kind} {value!r}, got {token!r}")
        return token[1]

    def parse_key(self) -> str:
        token = self.peek()
        if token is None or token[0] not in ("ident", "string"):
            raise ParseError(f"expected a property name, got {token!r}")
        self.take()
        return str(token[1])

    def parse_value(self) -> object:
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
        raise ParseError(f"unexpected token {token!r}")

    def parse_concat(self) -> object:
        value = self.parse_value()
        while True:
            token = self.peek()
            if token is None or token[0] != "punct" or token[1] != "+":
                return value
            self.take()
            value = concatenate(value, self.parse_value())

    def parse_map(self) -> Props:
        self.expect("punct", "{")
        result: Props = {}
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

    def parse_list(self) -> list[object]:
        self.expect("punct", "[")
        result: list[object] = []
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


def concatenate(left: object, right: object) -> object:
    if isinstance(left, list) and isinstance(right, list):
        return [*left, *right]
    if isinstance(left, str) and isinstance(right, str):
        return left + right
    raise ParseError(f"cannot concatenate {left!r} and {right!r}")


def parse_blueprint(source: str) -> list[tuple[str, Props]]:
    parser = Parser(tokenize(source))
    modules: list[tuple[str, Props]] = []
    while (token := parser.peek()) is not None:
        if token[0] not in ("ident", "string"):
            parser.take()
            continue
        module_type = str(parser.take()[1])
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


def load_modules(repository: str) -> dict[str, Module]:
    modules: dict[str, Module] = {}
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
                raise ParseError(f"cannot parse {relative}: {error}") from error
            for module_type, props in parsed:
                name = props.get("name")
                if isinstance(name, str) and name:
                    modules[name] = (module_type, props, path)
    return modules


def partition_of(props: Props) -> str:
    if props.get("system_ext_specific"):
        return "system_ext"
    if (
        props.get("vendor_specific")
        or props.get("vendor")
        or props.get("soc_specific")
        or props.get("proprietary")
    ):
        return "vendor"
    if props.get("product_specific") or props.get("product"):
        return "product"
    if props.get("device_specific"):
        return "odm"
    return "system"


# 64-bit architectures of build/soong/cc: the others (arm, x86, mips) are 32-bit.
_ARCH64 = ("arm64", "x86_64", "riscv64")


def bitnesses(props: Props) -> list[str]:
    """Install bitnesses of a cc module, from its own declarations.

    compile_multilib is explicit when set. Otherwise a prebuilt declares its
    architectures in an arch map, and sources given outside one build for every
    bitness the target supports.
    """
    multilib = props.get("compile_multilib")
    if multilib in ("64", "32", "both"):
        return ["64", "32"] if multilib == "both" else [str(multilib)]
    arches = props.get("arch")
    if isinstance(arches, dict) and arches:
        wide = [arch for arch in arches if arch in _ARCH64]
        narrow = [arch for arch in arches if arch not in _ARCH64]
        if wide and not narrow:
            return ["64"]
        if narrow and not wide:
            return ["32"]
    return ["64", "32"]


def listify(value: object) -> list[str]:
    if isinstance(value, list):
        return [item for item in value if isinstance(item, str)]
    if isinstance(value, str):
        return [value]
    return []


def app_package(props: Props, bp_path: str) -> str | None:
    manifest = props.get("manifest")
    if not isinstance(manifest, str) or not manifest:
        manifest = "AndroidManifest.xml"
    path = os.path.join(os.path.dirname(bp_path), manifest)
    if not os.path.isfile(path):
        return None
    try:
        # The manifest belongs to a module of this repository, not to untrusted input:
        # defusedxml would add a runtime dependency to a build script for nothing.
        root = ET.parse(path).getroot()  # nosec B314
    except ET.ParseError:
        return None
    package = root.get("package")
    return package if package else None


def init_service(props: Props, bp_path: str) -> tuple[str, bool] | None:
    """Return (service name, oneshot) declared by the module's init_rc."""
    stem = props.get("stem")
    name = props.get("name")
    binary = stem if isinstance(stem, str) else name
    services: list[tuple[str, bool, str]] = []
    for rc in listify(props.get("init_rc")):
        path = os.path.join(os.path.dirname(bp_path), rc)
        if not os.path.isfile(path):
            continue
        current: str | None = None
        current_binary = ""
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


def installs_for(module_type: str, props: Props, bp_path: str) -> list[tuple[str, str]]:
    partition = partition_of(props)
    stem = props.get("stem")
    name = props.get("name")
    if not isinstance(stem, str):
        stem = name if isinstance(name, str) else ""
    records: list[tuple[str, str]] = []
    # Soong neither builds nor installs a disabled module.
    if props.get("enabled") is False:
        return records
    if module_type in ("android_app", "android_app_import"):
        # A privileged app installs under priv-app (build/soong/java/app.go:853, :1099;
        # build/soong/java/app_import.go:462); any other app under app.
        appdir = "priv-app" if props.get("privileged") else "app"
        # android_app_import installs <partition>/<appdir>/<module>/<Filename>, Filename
        # defaulting to <module>.apk (build/soong/java/app_import.go:461,:498-504).
        apk = f"{stem}.apk"
        if module_type == "android_app_import":
            filename = props.get("filename")
            if isinstance(filename, str) and filename:
                apk = filename
        records.append(("0644", f"/{partition}/{appdir}/{stem}/{apk}"))
    elif module_type in ("cc_library_shared", "cc_prebuilt_library_shared"):
        # A shared library lands in <partition>/lib64 or /lib, under
        # relative_install_path when set (build/soong/cc/install.go).
        relative = props.get("relative_install_path")
        sub = "/" + relative.strip("/") if isinstance(relative, str) and relative else ""
        for bits in bitnesses(props):
            libdir = "lib64" if bits == "64" else "lib"
            records.append(("0644", f"/{partition}/{libdir}{sub}/{stem}.so"))
    elif module_type == "runtime_resource_overlay":
        # Soong installs an RRO flat, as <partition>/overlay/<name>.apk, with an
        # optional theme subdirectory (build/soong/java/rro.go:210).
        theme = props.get("theme")
        themes = "/" + theme.strip("/") if isinstance(theme, str) and theme else ""
        records.append(("0644", f"/{partition}/overlay{themes}/{stem}.apk"))
    elif module_type in ("cc_binary", "sh_binary"):
        filename = props.get("filename")
        if module_type == "sh_binary" and isinstance(filename, str):
            stem = filename
        bindir = f"/{partition}/bin"
        relative = props.get("relative_install_path")
        if isinstance(relative, str) and relative:
            bindir += "/" + relative.strip("/")
        records.append(("0755", bindir + "/" + stem))
        for rc in listify(props.get("init_rc")):
            records.append(("0644", f"/{partition}/etc/init/{os.path.basename(rc)}"))
    elif module_type == "java_library" and props.get("installable"):
        # An installable java_library is a jar in <partition>/framework.
        records.append(("0644", f"/{partition}/framework/{stem}.jar"))
    elif module_type == "prebuilt_etc":
        sources = listify(props.get("src")) + listify(props.get("srcs"))
        raw_filename = props.get("filename")
        filename = raw_filename if isinstance(raw_filename, str) and raw_filename else ""
        if not filename:
            if props.get("filename_from_src") and sources:
                filename = os.path.basename(sources[0])
            else:
                filename = stem
        base = f"/{partition}/etc"
        sub_dir = props.get("sub_dir")
        if isinstance(sub_dir, str) and sub_dir:
            base += "/" + sub_dir.strip("/")
        records.append(("0644", base + "/" + filename))
    return records


def has_ui(bp_path: str) -> bool:
    """Whether the module's directory holds the React UI sources."""
    return os.path.isfile(os.path.join(os.path.dirname(bp_path), "ui", "package.json"))


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        sys.stderr.write(
            f"usage: {os.path.basename(argv[0])} <repository> <module>|--list|--with-ui|--signed\n"
        )
        return 2
    repository, wanted = argv[1], argv[2]
    try:
        modules = load_modules(repository)
    except ParseError as error:
        sys.stderr.write(f"error: {error}\n")
        return 1
    if wanted in ("--list", "--with-ui", "--signed"):
        for name in sorted(modules):
            if wanted == "--with-ui" and not has_ui(modules[name][2]):
                continue
            # A module Soong signs with a certificate of the build (certificate: "platform"):
            # its APK is only accepted by the platform when it carries the ROM's key.
            if wanted == "--signed" and "certificate" not in modules[name][1]:
                continue
            print(name)
        return 0
    if wanted not in modules:
        sys.stderr.write(f"error: unknown overlay module: {wanted}\n")
        sys.stderr.write(f"available modules: {', '.join(sorted(modules))}\n")
        return 1

    module_type, props, bp_path = modules[wanted]
    print(f"TYPE\t{module_type}")
    print(f"BP\t{os.path.relpath(bp_path, repository)}")
    print(f"PARTITION\t{partition_of(props)}")
    if has_ui(bp_path):
        print("UI\t1")

    for mode, path in installs_for(module_type, props, bp_path):
        print(f"INSTALL\t{mode}\t{path}")

    package = (
        app_package(props, bp_path)
        if module_type in ("android_app", "android_app_import")
        else None
    )
    if package:
        print(f"PACKAGE\t{package}")

    service = None
    oneshot = False
    if module_type in ("cc_binary", "sh_binary"):
        info = init_service(props, bp_path)
        if info:
            service, oneshot = info
    if service:
        print(f"SERVICE\t{service}")
        if oneshot:
            print("ONESHOT\t1")

    if module_type in ("android_app", "android_app_import"):
        print("RESTART\tapp")
    elif service:
        print("RESTART\tservice")
    else:
        print("RESTART\tnone")

    def expand_required(owner: str, seen: set[str]) -> None:
        _, owner_props, _ = modules[owner]
        if owner_props.get("enabled") is False:
            return
        for required in listify(owner_props.get("required")):
            if required == wanted or required in seen or required not in modules:
                continue
            seen.add(required)
            print(f"REQUIRED\t{required}")
            required_type, required_props, required_bp = modules[required]
            for mode, path in installs_for(required_type, required_props, required_bp):
                print(f"INSTALL\t{mode}\t{path}")
            expand_required(required, seen)

    expand_required(wanted, set())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
