"""Tests of scripts/module-info.py, the Blueprint reader of the overlay."""

import os
import runpy
import sys
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest


def write_file(path: Path, text: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    return path


def build_repo(tmp_path: Path) -> Path:
    """An overlay with an app, its requirements, and every module type main() prints."""
    repo = tmp_path / "repo"
    write_file(
        repo / "overlay/app/Android.bp",
        """
android_app {
    name: "Assistant",
    privileged: true,
    manifest: "Custom.xml",
    required: ["Support", "Assistant", "Ghost", "Support"],
}
""",
    )
    write_file(repo / "overlay/app/Custom.xml", '<manifest package="com.example.assistant"/>')
    write_file(repo / "overlay/app/ui/package.json", "{}")
    write_file(
        repo / "overlay/support/Android.bp",
        """
android_app {
    name: "Support",
    required: ["Extra"],
}
""",
    )
    write_file(
        repo / "overlay/support/AndroidManifest.xml",
        '<manifest package="com.example.support"/>',
    )
    write_file(
        repo / "overlay/extra/Android.bp", 'prebuilt_etc { name: "Extra", src: "extra.conf" }'
    )
    write_file(repo / "overlay/extra/extra.conf", "")
    write_file(
        repo / "overlay/daemon/Android.bp", 'cc_binary { name: "Daemon", init_rc: ["daemon.rc"] }'
    )
    write_file(
        repo / "overlay/daemon/daemon.rc",
        """service daemon /system/bin/Daemon
    class core
    oneshot
""",
    )
    write_file(
        repo / "overlay/other/Android.bp", 'cc_binary { name: "Other", init_rc: ["other.rc"] }'
    )
    write_file(repo / "overlay/other/other.rc", "service other /system/bin/other\n    class core\n")
    write_file(repo / "overlay/tool/Android.bp", 'cc_binary { name: "Tool" }')
    write_file(repo / "overlay/theme/Android.bp", 'runtime_resource_overlay { name: "Theme" }')
    write_file(
        repo / "overlay/manager/Android.bp",
        """
android_app_import {
    name: "Manager",
    apk: "Manager.apk",
    filename: "Manager-app.apk",
    privileged: true,
}
""",
    )
    write_file(
        repo / "overlay/lib/Android.bp",
        'cc_prebuilt_library_shared { name: "libshim", compile_multilib: "64", srcs: ["libshim.so"] }',
    )
    write_file(repo / "overlay/notes.txt", "not a module\n")
    return repo


def test_unescape(script: Callable[[str], Any]) -> None:
    module = script("module-info.py")
    assert module.unescape('"a\\nb\\tc\\rd\\\\e"') == "a\nb\tc\rd\\e"
    with pytest.raises(module.ParseError, match="trailing backslash"):
        module.unescape('"a\\x')


def test_tokenize(script: Callable[[str], Any]) -> None:
    module = script("module-info.py")
    assert module.tokenize('// comment\nfoo 12 -3 "x\\n" {,') == [
        ("ident", "foo"),
        ("number", 12),
        ("number", -3),
        ("string", "x\n"),
        ("punct", "{"),
        ("punct", ","),
    ]
    assert module.tokenize("   ") == []
    with pytest.raises(module.ParseError, match="unexpected token"):
        module.tokenize("!")


def test_parser_errors(script: Callable[[str], Any]) -> None:
    module = script("module-info.py")
    parser = module.Parser
    assert parser([]).peek() is None
    with pytest.raises(module.ParseError, match="unexpected end of file"):
        parser([]).take()
    with pytest.raises(module.ParseError, match="unexpected end of file"):
        parser([]).parse_value()
    with pytest.raises(module.ParseError, match="property name"):
        parser([]).parse_key()
    with pytest.raises(module.ParseError, match="property name"):
        parser(module.tokenize("1")).parse_key()
    with pytest.raises(module.ParseError, match="unexpected token"):
        parser(module.tokenize("}")).parse_value()
    with pytest.raises(module.ParseError, match="expected ident"):
        parser(module.tokenize("}")).expect("ident")
    with pytest.raises(module.ParseError, match="expected punct ':'"):
        parser(module.tokenize(",")).expect("punct", ":")
    assert parser(module.tokenize("ident")).expect("ident") == "ident"
    assert parser(module.tokenize('"s"')).parse_key() == "s"
    with pytest.raises(module.ParseError, match="unterminated map"):
        parser(module.tokenize("{")).parse_map()
    with pytest.raises(module.ParseError, match="unterminated map"):
        parser(module.tokenize("{ name: 1")).parse_map()
    with pytest.raises(module.ParseError, match="unterminated list"):
        parser(module.tokenize("[1")).parse_list()
    with pytest.raises(module.ParseError, match="unexpected token"):
        parser(module.tokenize("[,]")).parse_list()


def test_parse_blueprint(script: Callable[[str], Any]) -> None:
    module = script("module-info.py")
    source = """
1
// a comment
top = "a" + "b"
items = ["x"] + ["y"]
loose 7
android_app {
    name: "App",
    flags: [true, false, ident, -3],
    nested: { key: "value" },
}
"quoted" { name: "X" }
"""
    assert module.parse_blueprint(source) == [
        (
            "android_app",
            {
                "name": "App",
                "flags": [True, False, "ident", -3],
                "nested": {"key": "value"},
            },
        ),
        ("quoted", {"name": "X"}),
    ]
    assert module.parse_blueprint("android_app {}") == [("android_app", {})]
    assert module.parse_blueprint("") == []
    with pytest.raises(module.ParseError, match="cannot concatenate"):
        module.parse_blueprint("x = 1 + 2")


def test_load_modules(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("module-info.py")
    repo = tmp_path / "repo"
    write_file(repo / "overlay/app/Android.bp", 'android_app { name: "App" }')
    write_file(repo / "overlay/notes.txt", "")
    write_file(repo / "overlay/anon/Android.bp", 'android_app { src: "x" }')
    write_file(repo / "overlay/number/Android.bp", "android_app { name: 7 }")
    write_file(repo / "overlay/empty/Android.bp", 'android_app { name: "" }')
    modules = module.load_modules(str(repo))
    assert list(modules) == ["App"]
    assert modules["App"][0] == "android_app"


def test_load_modules_wraps_errors(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("module-info.py")
    broken = tmp_path / "broken"
    write_file(broken / "overlay/app/Android.bp", 'android_app { name: "App"')
    with pytest.raises(module.ParseError, match="cannot parse overlay/app/Android.bp"):
        module.load_modules(str(broken))
    dangling = tmp_path / "dangling"
    (dangling / "overlay/app").mkdir(parents=True)
    os.symlink(tmp_path / "missing", dangling / "overlay/app/Android.bp")
    with pytest.raises(module.ParseError, match="cannot parse"):
        module.load_modules(str(dangling))


@pytest.mark.parametrize(
    ("props", "partition"),
    [
        ({"system_ext_specific": True}, "system_ext"),
        ({"vendor_specific": True}, "vendor"),
        ({"vendor": True}, "vendor"),
        ({"soc_specific": True}, "vendor"),
        ({"proprietary": True}, "vendor"),
        ({"product_specific": True}, "product"),
        ({"product": True}, "product"),
        ({"device_specific": True}, "odm"),
        ({}, "system"),
    ],
)
def test_partition_of(
    script: Callable[[str], Any], props: dict[str, object], partition: str
) -> None:
    module = script("module-info.py")
    assert module.partition_of(props) == partition


def test_listify(script: Callable[[str], Any]) -> None:
    module = script("module-info.py")
    assert module.listify(["a", 1, "b"]) == ["a", "b"]
    assert module.listify("a") == ["a"]
    assert module.listify(7) == []
    assert module.listify(None) == []


def test_app_package(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("module-info.py")
    bp = tmp_path / "overlay/app/Android.bp"
    write_file(bp, "")
    write_file(tmp_path / "overlay/app/Custom.xml", '<manifest package="com.example.custom"/>')
    assert module.app_package({"manifest": "Custom.xml"}, str(bp)) == "com.example.custom"
    write_file(
        tmp_path / "overlay/app/AndroidManifest.xml", '<manifest package="com.example.default"/>'
    )
    assert module.app_package({"manifest": 5}, str(bp)) == "com.example.default"
    assert module.app_package({"manifest": ""}, str(bp)) == "com.example.default"
    assert module.app_package({}, str(bp)) == "com.example.default"
    write_file(tmp_path / "overlay/app/AndroidManifest.xml", "<manifest>")
    assert module.app_package({}, str(bp)) is None
    write_file(tmp_path / "overlay/app/AndroidManifest.xml", "not xml")
    assert module.app_package({}, str(bp)) is None
    (tmp_path / "overlay/app/AndroidManifest.xml").unlink()
    assert module.app_package({}, str(bp)) is None


def test_init_service(script: Callable[[str], Any], tmp_path: Path) -> None:
    module = script("module-info.py")
    bp = str(tmp_path / "Android.bp")
    write_file(
        tmp_path / "daemon.rc",
        """service daemon /system/bin/Daemon
    class core
    oneshot
    # trailing comment
""",
    )
    assert module.init_service({"name": "Daemon", "init_rc": ["daemon.rc"]}, bp) == (
        "daemon",
        True,
    )
    assert module.init_service({"stem": "Daemon", "init_rc": ["daemon.rc"]}, bp) == (
        "daemon",
        True,
    )
    assert module.init_service({"name": "Daemon", "stem": 7, "init_rc": ["daemon.rc"]}, bp) == (
        "daemon",
        True,
    )
    write_file(tmp_path / "single.rc", "service other /system/bin/Other\n")
    assert module.init_service({"name": "Daemon", "init_rc": ["single.rc"]}, bp) == ("other", False)
    write_file(tmp_path / "multi.rc", "service one /system/bin/One\nservice two /system/bin/Two\n")
    assert module.init_service({"name": "Daemon", "init_rc": ["multi.rc"]}, bp) is None
    write_file(tmp_path / "empty.rc", "    oneshot\n")
    assert module.init_service({"name": "Daemon", "init_rc": ["empty.rc"]}, bp) is None
    assert module.init_service({"name": "Daemon", "init_rc": ["absent.rc"]}, bp) is None
    assert module.init_service({"name": "Daemon", "init_rc": 7}, bp) is None


@pytest.mark.parametrize(
    ("module_type", "props", "records"),
    [
        ("android_app", {"name": "App"}, [("0644", "/system/app/App/App.apk")]),
        (
            "android_app",
            {"name": "App", "privileged": True},
            [("0644", "/system/priv-app/App/App.apk")],
        ),
        (
            "android_app_import",
            {"name": "App", "stem": "custom", "product_specific": True},
            [("0644", "/product/app/custom/custom.apk")],
        ),
        (
            "android_app_import",
            {"name": "Manager", "filename": "Manager-app.apk", "privileged": True},
            [("0644", "/system/priv-app/Manager/Manager-app.apk")],
        ),
        (
            "android_app_import",
            {"name": "Manager", "filename": 7},
            [("0644", "/system/app/Manager/Manager.apk")],
        ),
        (
            "cc_prebuilt_library_shared",
            {"name": "libx", "compile_multilib": "64"},
            [("0644", "/system/lib64/libx.so")],
        ),
        (
            "cc_prebuilt_library_shared",
            {"name": "libx", "compile_multilib": "32", "relative_install_path": "hw/"},
            [("0644", "/system/lib/hw/libx.so")],
        ),
        (
            "cc_library_shared",
            {"name": "libx", "compile_multilib": "both"},
            [("0644", "/system/lib64/libx.so"), ("0644", "/system/lib/libx.so")],
        ),
        (
            "cc_prebuilt_library_shared",
            {"name": "libx", "stem": "liby", "arch": {"arm64": {"srcs": ["a.so"]}}},
            [("0644", "/system/lib64/liby.so")],
        ),
        (
            "cc_prebuilt_library_shared",
            {"name": "libx", "arch": {"arm": {"srcs": ["a.so"]}}},
            [("0644", "/system/lib/libx.so")],
        ),
        (
            "cc_prebuilt_library_shared",
            {"name": "libx", "arch": {"arm": {}, "arm64": {}}},
            [("0644", "/system/lib64/libx.so"), ("0644", "/system/lib/libx.so")],
        ),
        (
            "cc_prebuilt_library_shared",
            {"name": "libx"},
            [("0644", "/system/lib64/libx.so"), ("0644", "/system/lib/libx.so")],
        ),
        (
            "runtime_resource_overlay",
            {"name": "Theme", "theme": "/dark/"},
            [("0644", "/system/overlay/dark/Theme.apk")],
        ),
        (
            "runtime_resource_overlay",
            {"name": "Theme", "theme": 7},
            [("0644", "/system/overlay/Theme.apk")],
        ),
        (
            "cc_binary",
            {"name": "Bin", "relative_install_path": "hw/", "init_rc": ["bin.rc", "sub/x.rc"]},
            [
                ("0755", "/system/bin/hw/Bin"),
                ("0644", "/system/etc/init/bin.rc"),
                ("0644", "/system/etc/init/x.rc"),
            ],
        ),
        ("cc_binary", {"name": "Bin", "relative_install_path": 7}, [("0755", "/system/bin/Bin")]),
        (
            "java_library",
            {"name": "Jar", "installable": True},
            [("0644", "/system/framework/Jar.jar")],
        ),
        ("java_library", {"name": "Jar"}, []),
        (
            "prebuilt_etc",
            {"name": "File", "filename": "f.conf", "sub_dir": "configs"},
            [("0644", "/system/etc/configs/f.conf")],
        ),
        (
            "prebuilt_etc",
            {"name": "Src", "filename_from_src": True, "srcs": ["a.txt", "b.txt"]},
            [("0644", "/system/etc/a.txt")],
        ),
        (
            "prebuilt_etc",
            {"name": "Src", "filename_from_src": True, "src": "c.txt"},
            [("0644", "/system/etc/c.txt")],
        ),
        (
            "prebuilt_etc",
            {"name": "Src", "filename_from_src": True},
            [("0644", "/system/etc/Src")],
        ),
        ("prebuilt_etc", {"name": "Src", "filename": 5}, [("0644", "/system/etc/Src")]),
        (
            "prebuilt_etc",
            {"name": "Src", "filename": "f", "sub_dir": 7},
            [("0644", "/system/etc/f")],
        ),
        (
            "sh_binary",
            {"name": "tool", "filename": "run-tool", "init_rc": ["tool.rc"]},
            [("0755", "/system/bin/run-tool"), ("0644", "/system/etc/init/tool.rc")],
        ),
        ("sh_binary", {"name": "tool"}, [("0755", "/system/bin/tool")]),
        ("android_app", {"name": "Off", "enabled": False}, []),
        ("unknown_type", {"name": "X"}, []),
        ("android_app", {}, [("0644", "/system/app//.apk")]),
    ],
)
def test_installs_for(
    script: Callable[[str], Any],
    module_type: str,
    props: dict[str, object],
    records: list[tuple[str, str]],
) -> None:
    module = script("module-info.py")
    assert module.installs_for(module_type, props, "/repo/overlay/app/Android.bp") == records


def test_main_usage(script: Callable[[str], Any], capsys: pytest.CaptureFixture[str]) -> None:
    module = script("module-info.py")
    assert module.main(["module-info.py"]) == 2
    assert "usage:" in capsys.readouterr().err


def test_main_parse_error(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    write_file(tmp_path / "repo/overlay/app/Android.bp", 'android_app { name: "App"')
    assert module.main(["module-info.py", str(tmp_path / "repo"), "App"]) == 1
    assert "cannot parse" in capsys.readouterr().err


def test_main_list(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "--list"]) == 0
    assert set(capsys.readouterr().out.splitlines()) == {
        "Assistant",
        "Daemon",
        "Extra",
        "Manager",
        "Other",
        "Support",
        "Theme",
        "Tool",
        "libshim",
    }


def test_main_unknown_module(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "Ghost"]) == 1
    error = capsys.readouterr().err
    assert "unknown overlay module: Ghost" in error
    assert "available modules:" in error


def test_main_app(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "Assistant"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\tandroid_app",
        "BP\toverlay/app/Android.bp",
        "PARTITION\tsystem",
        "UI\t1",
        "INSTALL\t0644\t/system/priv-app/Assistant/Assistant.apk",
        "PACKAGE\tcom.example.assistant",
        "RESTART\tapp",
        "REQUIRED\tSupport",
        "INSTALL\t0644\t/system/app/Support/Support.apk",
        "REQUIRED\tExtra",
        "INSTALL\t0644\t/system/etc/Extra",
    ]


def test_main_import_and_library(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "Manager"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\tandroid_app_import",
        "BP\toverlay/manager/Android.bp",
        "PARTITION\tsystem",
        "INSTALL\t0644\t/system/priv-app/Manager/Manager-app.apk",
        "RESTART\tapp",
    ]
    assert module.main(["module-info.py", str(repo), "libshim"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\tcc_prebuilt_library_shared",
        "BP\toverlay/lib/Android.bp",
        "PARTITION\tsystem",
        "INSTALL\t0644\t/system/lib64/libshim.so",
        "RESTART\tnone",
    ]


def test_main_service(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "Daemon"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\tcc_binary",
        "BP\toverlay/daemon/Android.bp",
        "PARTITION\tsystem",
        "INSTALL\t0755\t/system/bin/Daemon",
        "INSTALL\t0644\t/system/etc/init/daemon.rc",
        "SERVICE\tdaemon",
        "ONESHOT\t1",
        "RESTART\tservice",
    ]
    assert module.main(["module-info.py", str(repo), "Other"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\tcc_binary",
        "BP\toverlay/other/Android.bp",
        "PARTITION\tsystem",
        "INSTALL\t0755\t/system/bin/Other",
        "INSTALL\t0644\t/system/etc/init/other.rc",
        "SERVICE\tother",
        "RESTART\tservice",
    ]


def test_main_without_service_or_package(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "Tool"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\tcc_binary",
        "BP\toverlay/tool/Android.bp",
        "PARTITION\tsystem",
        "INSTALL\t0755\t/system/bin/Tool",
        "RESTART\tnone",
    ]
    assert module.main(["module-info.py", str(repo), "Theme"]) == 0
    assert capsys.readouterr().out.splitlines() == [
        "TYPE\truntime_resource_overlay",
        "BP\toverlay/theme/Android.bp",
        "PARTITION\tsystem",
        "INSTALL\t0644\t/system/overlay/Theme.apk",
        "RESTART\tnone",
    ]


def test_main_disabled_module_installs_nothing(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    write_file(
        tmp_path / "repo/overlay/off/Android.bp",
        'android_app { name: "Off", enabled: false, required: ["Dep"] }\n'
        'prebuilt_etc { name: "Dep" }\n',
    )
    assert module.main(["module-info.py", str(tmp_path / "repo"), "Off"]) == 0
    out = capsys.readouterr().out
    assert "INSTALL" not in out and "REQUIRED" not in out


def test_main_signed(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    write_file(
        repo / "overlay/plain/Android.bp",
        'android_app { name: "Plain" }\n'
        'android_app { name: "Signed", certificate: "platform" }\n',
    )
    assert module.main(["module-info.py", str(repo), "--signed"]) == 0
    assert set(capsys.readouterr().out.splitlines()) == {"Signed"}


def test_main_with_ui(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    assert module.main(["module-info.py", str(repo), "--with-ui"]) == 0
    assert capsys.readouterr().out.splitlines() == ["Assistant"]


def test_main_list_filters_are_independent(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    # The two list filters select on different properties and must not hide each other:
    # the fixture has a signed app and an app with a UI.
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    write_file(
        repo / "overlay/plain/Android.bp",
        'android_app { name: "Plain" }\n'
        'android_app { name: "Signed", certificate: "platform" }\n',
    )
    assert module.main(["module-info.py", str(repo), "--signed"]) == 0
    assert set(capsys.readouterr().out.splitlines()) == {"Signed"}
    assert module.main(["module-info.py", str(repo), "--with-ui"]) == 0
    assert capsys.readouterr().out.splitlines() == ["Assistant"]


def test_main_with_ui_needs_the_ui_package(
    script: Callable[[str], Any], tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    # A module carries a UI when its directory holds ui/package.json: an empty ui
    # directory is not enough, and a module that has one is listed.
    module = script("module-info.py")
    repo = build_repo(tmp_path)
    write_file(repo / "overlay/plain/Android.bp", 'android_app { name: "Plain" }\n')
    (repo / "overlay/plain/ui").mkdir(parents=True)
    (repo / "overlay/plain/ui/package.json").write_text("{}\n", encoding="utf-8")
    assert module.main(["module-info.py", str(repo), "--with-ui"]) == 0
    assert capsys.readouterr().out.splitlines() == ["Assistant", "Plain"]


def test_entry_point(scripts_dir: Path, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    repo = build_repo(tmp_path)
    monkeypatch.setattr(sys, "argv", ["module-info.py", str(repo), "--list"])
    with pytest.raises(SystemExit) as exit_info:
        runpy.run_path(str(scripts_dir / "module-info.py"), run_name="__main__")
    assert exit_info.value.code == 0
