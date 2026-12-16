#!/usr/bin/env python3
"""Deterministically generate MailPulse.xcodeproj/project.pbxproj and MailPulse.xcscheme."""

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
XCODEPROJ = ROOT / "MailPulse.xcodeproj"
SCHEMES_DIR = XCODEPROJ / "xcshareddata" / "xcschemes"


def make_id(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def q(val: str) -> str:
    """Quote a pbxproj string when needed."""
    safe_chars = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/")
    if val and all(c in safe_chars for c in val):
        return val
    escaped = val.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def discover_swift_files(rel_dir: str) -> list[str]:
    base = ROOT / rel_dir
    if not base.exists():
        return []
    files = [p.relative_to(ROOT).as_posix() for p in base.rglob("*.swift")]
    return sorted(files)


def build_pbxproj() -> str:
    core_files = discover_swift_files("Packages/MailPulseCore/Sources/MailPulseCore")
    app_files = discover_swift_files("App/Sources")
    widget_files = discover_swift_files("Widget/Sources")

    # Fallback placeholder check not needed if files exist, but keep deterministic
    system_frameworks = [
        ("WidgetKit", "System/Library/Frameworks/WidgetKit.framework"),
        ("SwiftUI", "System/Library/Frameworks/SwiftUI.framework"),
        ("EventKit", "System/Library/Frameworks/EventKit.framework"),
        ("Network", "System/Library/Frameworks/Network.framework"),
        ("Security", "System/Library/Frameworks/Security.framework"),
        ("UserNotifications", "System/Library/Frameworks/UserNotifications.framework"),
        ("LocalAuthentication", "System/Library/Frameworks/LocalAuthentication.framework"),
        ("AppKit", "System/Library/Frameworks/AppKit.framework"),
    ]

    # Fixed IDs
    root_project_id = make_id("PROJECT::MailPulse")
    main_group_id = make_id("GROUP::Main")
    products_group_id = make_id("GROUP::Products")
    frameworks_group_id = make_id("GROUP::Frameworks")

    group_app_id = make_id("GROUP::App")
    group_app_sources_id = make_id("GROUP::App/Sources")
    group_widget_id = make_id("GROUP::Widget")
    group_widget_sources_id = make_id("GROUP::Widget/Sources")
    group_core_id = make_id("GROUP::MailPulseCore")
    group_assets_id = make_id("GROUP::Assets")

    # Product FileRefs
    prod_app_id = make_id("PRODUCT::MailPulse.app")
    prod_widget_id = make_id("PRODUCT::MailPulseWidget.appex")
    prod_core_id = make_id("PRODUCT::libMailPulseCore.a")

    # Target IDs
    target_app_id = make_id("TARGET::MailPulse")
    target_widget_id = make_id("TARGET::MailPulseWidget")
    target_core_id = make_id("TARGET::MailPulseCore")

    # Config list IDs
    proj_cfg_list_id = make_id("CFGLIST::Project")
    proj_cfg_debug_id = make_id("CFG::Project::Debug")
    proj_cfg_release_id = make_id("CFG::Project::Release")

    app_cfg_list_id = make_id("CFGLIST::MailPulse")
    app_cfg_debug_id = make_id("CFG::MailPulse::Debug")
    app_cfg_release_id = make_id("CFG::MailPulse::Release")

    widget_cfg_list_id = make_id("CFGLIST::MailPulseWidget")
    widget_cfg_debug_id = make_id("CFG::MailPulseWidget::Debug")
    widget_cfg_release_id = make_id("CFG::MailPulseWidget::Release")

    core_cfg_list_id = make_id("CFGLIST::MailPulseCore")
    core_cfg_debug_id = make_id("CFG::MailPulseCore::Debug")
    core_cfg_release_id = make_id("CFG::MailPulseCore::Release")

    # Build Phase IDs
    core_sources_phase = make_id("PHASE::Core::Sources")
    core_frameworks_phase = make_id("PHASE::Core::Frameworks")

    widget_sources_phase = make_id("PHASE::Widget::Sources")
    widget_frameworks_phase = make_id("PHASE::Widget::Frameworks")
    widget_resources_phase = make_id("PHASE::Widget::Resources")

    app_sources_phase = make_id("PHASE::App::Sources")
    app_frameworks_phase = make_id("PHASE::App::Frameworks")
    app_resources_phase = make_id("PHASE::App::Resources")
    app_embed_phase = make_id("PHASE::App::EmbedPlugIns")

    # Target Dependencies
    dep_app_core_id = make_id("DEP::App->Core")
    proxy_app_core_id = make_id("PROXY::App->Core")
    dep_app_widget_id = make_id("DEP::App->Widget")
    proxy_app_widget_id = make_id("PROXY::App->Widget")
    dep_widget_core_id = make_id("DEP::Widget->Core")
    proxy_widget_core_id = make_id("PROXY::Widget->Core")

    # Static resource & plist FileRefs
    ref_app_info_plist = make_id("FILEREF::App/Info.plist")
    ref_app_entitlements = make_id("FILEREF::App/MailPulse.entitlements")
    ref_app_xcassets = make_id("FILEREF::App/Assets.xcassets")
    ref_assets_icns = make_id("FILEREF::Assets/AppIcon.icns")
    ref_widget_info_plist = make_id("FILEREF::Widget/Info.plist")
    ref_widget_entitlements = make_id("FILEREF::Widget/MailPulseWidget.entitlements")

    bf_app_xcassets = make_id("BUILDFILE::App/Assets.xcassets")
    bf_app_icns = make_id("BUILDFILE::Assets/AppIcon.icns")
    bf_app_embed_widget = make_id("BUILDFILE::Embed::MailPulseWidget.appex")

    bf_app_core_lib = make_id("BUILDFILE::App::libMailPulseCore.a")
    bf_widget_core_lib = make_id("BUILDFILE::Widget::libMailPulseCore.a")

    lines: list[str] = []
    lines.append("// !$*UTF8*$!")
    lines.append("{")
    lines.append("\tarchiveVersion = 1;")
    lines.append("\tclasses = {")
    lines.append("\t};")
    lines.append("\tobjectVersion = 56;")
    lines.append("\tobjects = {")
    lines.append("")

    # --- PBXBuildFile ---
    lines.append("/* Begin PBXBuildFile section */")

    core_bf_ids = []
    for path in core_files:
        bf_id = make_id(f"BUILDFILE::Core::{path}")
        fr_id = make_id(f"FILEREF::{path}")
        core_bf_ids.append(bf_id)
        lines.append(f"\t\t{bf_id} /* {Path(path).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {Path(path).name} */; }};")

    widget_bf_ids = []
    for path in widget_files:
        bf_id = make_id(f"BUILDFILE::Widget::{path}")
        fr_id = make_id(f"FILEREF::{path}")
        widget_bf_ids.append(bf_id)
        lines.append(f"\t\t{bf_id} /* {Path(path).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {Path(path).name} */; }};")

    app_bf_ids = []
    for path in app_files:
        bf_id = make_id(f"BUILDFILE::App::{path}")
        fr_id = make_id(f"FILEREF::{path}")
        app_bf_ids.append(bf_id)
        lines.append(f"\t\t{bf_id} /* {Path(path).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {Path(path).name} */; }};")

    # Resources & Embed
    lines.append(f"\t\t{bf_app_xcassets} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {ref_app_xcassets} /* Assets.xcassets */; }};")
    lines.append(f"\t\t{bf_app_icns} /* AppIcon.icns in Resources */ = {{isa = PBXBuildFile; fileRef = {ref_assets_icns} /* AppIcon.icns */; }};")
    lines.append(
        f"\t\t{bf_app_embed_widget} /* MailPulseWidget.appex in Embed Foundation Extensions */ = "
        f"{{isa = PBXBuildFile; fileRef = {prod_widget_id} /* MailPulseWidget.appex */; "
        f"settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};"
    )

    # Frameworks BuildFiles
    lines.append(f"\t\t{bf_app_core_lib} /* libMailPulseCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_core_id} /* libMailPulseCore.a */; }};")
    lines.append(f"\t\t{bf_widget_core_lib} /* libMailPulseCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_core_id} /* libMailPulseCore.a */; }};")

    fw_refs = {}
    app_fw_bfs = [bf_app_core_lib]
    widget_fw_bfs = [bf_widget_core_lib]
    for fw_name, fw_path in system_frameworks:
        fr_id = make_id(f"FILEREF::FW::{fw_name}")
        fw_refs[fw_name] = (fr_id, fw_path)
        bf_app = make_id(f"BUILDFILE::App::FW::{fw_name}")
        app_fw_bfs.append(bf_app)
        lines.append(f"\t\t{bf_app} /* {fw_name}.framework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {fw_name}.framework */; }};")
        if fw_name in ("WidgetKit", "SwiftUI", "LocalAuthentication"):
            bf_wid = make_id(f"BUILDFILE::Widget::FW::{fw_name}")
            widget_fw_bfs.append(bf_wid)
            lines.append(f"\t\t{bf_wid} /* {fw_name}.framework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {fw_name}.framework */; }};")

    lines.append("/* End PBXBuildFile section */")
    lines.append("")

    # --- PBXContainerItemProxy ---
    lines.append("/* Begin PBXContainerItemProxy section */")
    for proxy_id, remote_id, info_name in [
        (proxy_app_core_id, target_core_id, "MailPulseCore"),
        (proxy_app_widget_id, target_widget_id, "MailPulseWidget"),
        (proxy_widget_core_id, target_core_id, "MailPulseCore"),
    ]:
        lines.append(
            f"\t\t{proxy_id} /* PBXContainerItemProxy */ = {{\n"
            f"\t\t\tisa = PBXContainerItemProxy;\n"
            f"\t\t\tcontainerPortal = {root_project_id} /* Project object */;\n"
            f"\t\t\tproxyType = 1;\n"
            f"\t\t\tremoteGlobalIDString = {remote_id};\n"
            f"\t\t\tremoteInfo = {q(info_name)};\n"
            f"\t\t}};"
        )
    lines.append("/* End PBXContainerItemProxy section */")
    lines.append("")

    # --- PBXCopyFilesBuildPhase ---
    lines.append("/* Begin PBXCopyFilesBuildPhase section */")
    lines.append(
        f"\t\t{app_embed_phase} /* Embed Foundation Extensions */ = {{\n"
        f"\t\t\tisa = PBXCopyFilesBuildPhase;\n"
        f"\t\t\tbuildActionMask = 2147483647;\n"
        f"\t\t\tdstPath = \"\";\n"
        f"\t\t\tdstSubfolderSpec = 13;\n"
        f"\t\t\tfiles = (\n"
        f"\t\t\t\t{bf_app_embed_widget} /* MailPulseWidget.appex in Embed Foundation Extensions */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = \"Embed Foundation Extensions\";\n"
        f"\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        f"\t\t}};"
    )
    lines.append("/* End PBXCopyFilesBuildPhase section */")
    lines.append("")

    # --- PBXFileReference ---
    lines.append("/* Begin PBXFileReference section */")
    lines.append(f"\t\t{prod_app_id} /* MailPulse.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = MailPulse.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
    lines.append(f"\t\t{prod_widget_id} /* MailPulseWidget.appex */ = {{isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = MailPulseWidget.appex; sourceTree = BUILT_PRODUCTS_DIR; }};")
    lines.append(f"\t\t{prod_core_id} /* libMailPulseCore.a */ = {{isa = PBXFileReference; explicitFileType = archive.ar; includeInIndex = 0; path = libMailPulseCore.a; sourceTree = BUILT_PRODUCTS_DIR; }};")

    lines.append(f"\t\t{ref_app_info_plist} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = App/Info.plist; sourceTree = SOURCE_ROOT; }};")
    lines.append(f"\t\t{ref_app_entitlements} /* MailPulse.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = App/MailPulse.entitlements; sourceTree = SOURCE_ROOT; }};")
    lines.append(f"\t\t{ref_app_xcassets} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = App/Assets.xcassets; sourceTree = SOURCE_ROOT; }};")
    lines.append(f"\t\t{ref_assets_icns} /* AppIcon.icns */ = {{isa = PBXFileReference; lastKnownFileType = image.icns; path = Assets/AppIcon.icns; sourceTree = SOURCE_ROOT; }};")
    lines.append(f"\t\t{ref_widget_info_plist} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Widget/Info.plist; sourceTree = SOURCE_ROOT; }};")
    lines.append(f"\t\t{ref_widget_entitlements} /* MailPulseWidget.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = Widget/MailPulseWidget.entitlements; sourceTree = SOURCE_ROOT; }};")

    for path in core_files + widget_files + app_files:
        fr_id = make_id(f"FILEREF::{path}")
        lines.append(f"\t\t{fr_id} /* {Path(path).name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(path)}; sourceTree = SOURCE_ROOT; }};")

    for fw_name, (fr_id, fw_path) in fw_refs.items():
        lines.append(f"\t\t{fr_id} /* {fw_name}.framework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = {fw_name}.framework; path = {q(fw_path)}; sourceTree = SDKROOT; }};")

    lines.append("/* End PBXFileReference section */")
    lines.append("")

    # --- PBXFrameworksBuildPhase ---
    lines.append("/* Begin PBXFrameworksBuildPhase section */")
    lines.append(f"\t\t{core_frameworks_phase} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};")
    lines.append(f"\t\t{widget_frameworks_phase} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (")
    for bf in widget_fw_bfs:
        lines.append(f"\t\t\t\t{bf},")
    lines.append("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};")
    lines.append(f"\t\t{app_frameworks_phase} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (")
    for bf in app_fw_bfs:
        lines.append(f"\t\t\t\t{bf},")
    lines.append("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};")
    lines.append("/* End PBXFrameworksBuildPhase section */")
    lines.append("")

    # --- PBXGroup ---
    lines.append("/* Begin PBXGroup section */")
    lines.append(
        f"\t\t{main_group_id} = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"\t\t\t\t{group_app_id} /* App */,\n"
        f"\t\t\t\t{group_widget_id} /* Widget */,\n"
        f"\t\t\t\t{group_core_id} /* MailPulseCore */,\n"
        f"\t\t\t\t{group_assets_id} /* Assets */,\n"
        f"\t\t\t\t{frameworks_group_id} /* Frameworks */,\n"
        f"\t\t\t\t{products_group_id} /* Products */,\n"
        f"\t\t\t);\n"
        f"\t\t\tsourceTree = \"<group>\";\n"
        f"\t\t}};"
    )
    lines.append(
        f"\t\t{group_app_id} /* App */ = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"\t\t\t\t{group_app_sources_id} /* Sources */,\n"
        f"\t\t\t\t{ref_app_info_plist} /* Info.plist */,\n"
        f"\t\t\t\t{ref_app_entitlements} /* MailPulse.entitlements */,\n"
        f"\t\t\t\t{ref_app_xcassets} /* Assets.xcassets */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = App;\n"
        f"\t\t\tsourceTree = \"<group>\";\n"
        f"\t\t}};"
    )
    lines.append(f"\t\t{group_app_sources_id} /* Sources */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (")
    for p in app_files:
        lines.append(f"\t\t\t\t{make_id(f'FILEREF::{p}')} /* {Path(p).name} */,")
    lines.append("\t\t\t);\n\t\t\tname = Sources;\n\t\t\tsourceTree = \"<group>\";\n\t\t};")

    lines.append(
        f"\t\t{group_widget_id} /* Widget */ = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"\t\t\t\t{group_widget_sources_id} /* Sources */,\n"
        f"\t\t\t\t{ref_widget_info_plist} /* Info.plist */,\n"
        f"\t\t\t\t{ref_widget_entitlements} /* MailPulseWidget.entitlements */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = Widget;\n"
        f"\t\t\tsourceTree = \"<group>\";\n"
        f"\t\t}};"
    )
    lines.append(f"\t\t{group_widget_sources_id} /* Sources */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (")
    for p in widget_files:
        lines.append(f"\t\t\t\t{make_id(f'FILEREF::{p}')} /* {Path(p).name} */,")
    lines.append("\t\t\t);\n\t\t\tname = Sources;\n\t\t\tsourceTree = \"<group>\";\n\t\t};")

    lines.append(f"\t\t{group_core_id} /* MailPulseCore */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (")
    for p in core_files:
        lines.append(f"\t\t\t\t{make_id(f'FILEREF::{p}')} /* {Path(p).name} */,")
    lines.append("\t\t\t);\n\t\t\tname = MailPulseCore;\n\t\t\tsourceTree = \"<group>\";\n\t\t};")

    lines.append(
        f"\t\t{group_assets_id} /* Assets */ = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"\t\t\t\t{ref_assets_icns} /* AppIcon.icns */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = Assets;\n"
        f"\t\t\tsourceTree = \"<group>\";\n"
        f"\t\t}};"
    )

    lines.append(f"\t\t{frameworks_group_id} /* Frameworks */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (")
    for fw_name, (fr_id, _) in fw_refs.items():
        lines.append(f"\t\t\t\t{fr_id} /* {fw_name}.framework */,")
    lines.append("\t\t\t);\n\t\t\tname = Frameworks;\n\t\t\tsourceTree = \"<group>\";\n\t\t};")

    lines.append(
        f"\t\t{products_group_id} /* Products */ = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"\t\t\t\t{prod_app_id} /* MailPulse.app */,\n"
        f"\t\t\t\t{prod_widget_id} /* MailPulseWidget.appex */,\n"
        f"\t\t\t\t{prod_core_id} /* libMailPulseCore.a */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = Products;\n"
        f"\t\t\tsourceTree = \"<group>\";\n"
        f"\t\t}};"
    )
    lines.append("/* End PBXGroup section */")
    lines.append("")

    # --- PBXNativeTarget ---
    lines.append("/* Begin PBXNativeTarget section */")
    lines.append(
        f"\t\t{target_core_id} /* MailPulseCore */ = {{\n"
        f"\t\t\tisa = PBXNativeTarget;\n"
        f"\t\t\tbuildConfigurationList = {core_cfg_list_id} /* Build configuration list for PBXNativeTarget \"MailPulseCore\" */;\n"
        f"\t\t\tbuildPhases = (\n"
        f"\t\t\t\t{core_sources_phase} /* Sources */,\n"
        f"\t\t\t\t{core_frameworks_phase} /* Frameworks */,\n"
        f"\t\t\t);\n"
        f"\t\t\tbuildRules = (\n"
        f"\t\t\t);\n"
        f"\t\t\tdependencies = (\n"
        f"\t\t\t);\n"
        f"\t\t\tname = MailPulseCore;\n"
        f"\t\t\tproductName = MailPulseCore;\n"
        f"\t\t\tproductReference = {prod_core_id} /* libMailPulseCore.a */;\n"
        f"\t\t\tproductType = \"com.apple.product-type.library.static\";\n"
        f"\t\t}};"
    )
    lines.append(
        f"\t\t{target_widget_id} /* MailPulseWidget */ = {{\n"
        f"\t\t\tisa = PBXNativeTarget;\n"
        f"\t\t\tbuildConfigurationList = {widget_cfg_list_id} /* Build configuration list for PBXNativeTarget \"MailPulseWidget\" */;\n"
        f"\t\t\tbuildPhases = (\n"
        f"\t\t\t\t{widget_sources_phase} /* Sources */,\n"
        f"\t\t\t\t{widget_frameworks_phase} /* Frameworks */,\n"
        f"\t\t\t\t{widget_resources_phase} /* Resources */,\n"
        f"\t\t\t);\n"
        f"\t\t\tbuildRules = (\n"
        f"\t\t\t);\n"
        f"\t\t\tdependencies = (\n"
        f"\t\t\t\t{dep_widget_core_id} /* PBXTargetDependency */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = MailPulseWidget;\n"
        f"\t\t\tproductName = MailPulseWidget;\n"
        f"\t\t\tproductReference = {prod_widget_id} /* MailPulseWidget.appex */;\n"
        f"\t\t\tproductType = \"com.apple.product-type.app-extension\";\n"
        f"\t\t}};"
    )
    lines.append(
        f"\t\t{target_app_id} /* MailPulse */ = {{\n"
        f"\t\t\tisa = PBXNativeTarget;\n"
        f"\t\t\tbuildConfigurationList = {app_cfg_list_id} /* Build configuration list for PBXNativeTarget \"MailPulse\" */;\n"
        f"\t\t\tbuildPhases = (\n"
        f"\t\t\t\t{app_sources_phase} /* Sources */,\n"
        f"\t\t\t\t{app_frameworks_phase} /* Frameworks */,\n"
        f"\t\t\t\t{app_resources_phase} /* Resources */,\n"
        f"\t\t\t\t{app_embed_phase} /* Embed Foundation Extensions */,\n"
        f"\t\t\t);\n"
        f"\t\t\tbuildRules = (\n"
        f"\t\t\t);\n"
        f"\t\t\tdependencies = (\n"
        f"\t\t\t\t{dep_app_core_id} /* PBXTargetDependency */,\n"
        f"\t\t\t\t{dep_app_widget_id} /* PBXTargetDependency */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = MailPulse;\n"
        f"\t\t\tproductName = MailPulse;\n"
        f"\t\t\tproductReference = {prod_app_id} /* MailPulse.app */;\n"
        f"\t\t\tproductType = \"com.apple.product-type.application\";\n"
        f"\t\t}};"
    )
    lines.append("/* End PBXNativeTarget section */")
    lines.append("")

    # --- PBXProject ---
    lines.append("/* Begin PBXProject section */")
    lines.append(
        f"\t\t{root_project_id} /* Project object */ = {{\n"
        f"\t\t\tisa = PBXProject;\n"
        f"\t\t\tattributes = {{\n"
        f"\t\t\t\tBuildIndependentTargetsInParallel = 1;\n"
        f"\t\t\t\tLastSwiftUpdateCheck = 1600;\n"
        f"\t\t\t\tLastUpgradeCheck = 1600;\n"
        f"\t\t\t}};\n"
        f"\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject \"MailPulse\" */;\n"
        f"\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n"
        f"\t\t\tdevelopmentRegion = zh_CN;\n"
        f"\t\t\thasScannedForEncodings = 0;\n"
        f"\t\t\tknownRegions = (\n"
        f"\t\t\t\ten,\n"
        f"\t\t\t\tzh_CN,\n"
        f"\t\t\t\tBase,\n"
        f"\t\t\t);\n"
        f"\t\t\tmainGroup = {main_group_id};\n"
        f"\t\t\tproductRefGroup = {products_group_id} /* Products */;\n"
        f"\t\t\tprojectDirPath = \"\";\n"
        f"\t\t\tprojectRoot = \"\";\n"
        f"\t\t\ttargets = (\n"
        f"\t\t\t\t{target_app_id} /* MailPulse */,\n"
        f"\t\t\t\t{target_widget_id} /* MailPulseWidget */,\n"
        f"\t\t\t\t{target_core_id} /* MailPulseCore */,\n"
        f"\t\t\t);\n"
        f"\t\t}};"
    )
    lines.append("/* End PBXProject section */")
    lines.append("")

    # --- PBXResourcesBuildPhase ---
    lines.append("/* Begin PBXResourcesBuildPhase section */")
    lines.append(
        f"\t\t{widget_resources_phase} /* Resources */ = {{\n"
        f"\t\t\tisa = PBXResourcesBuildPhase;\n"
        f"\t\t\tbuildActionMask = 2147483647;\n"
        f"\t\t\tfiles = (\n"
        f"\t\t\t);\n"
        f"\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        f"\t\t}};"
    )
    lines.append(
        f"\t\t{app_resources_phase} /* Resources */ = {{\n"
        f"\t\t\tisa = PBXResourcesBuildPhase;\n"
        f"\t\t\tbuildActionMask = 2147483647;\n"
        f"\t\t\tfiles = (\n"
        f"\t\t\t\t{bf_app_xcassets} /* Assets.xcassets in Resources */,\n"
        f"\t\t\t\t{bf_app_icns} /* AppIcon.icns in Resources */,\n"
        f"\t\t\t);\n"
        f"\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        f"\t\t}};"
    )
    lines.append("/* End PBXResourcesBuildPhase section */")
    lines.append("")

    # --- PBXSourcesBuildPhase ---
    lines.append("/* Begin PBXSourcesBuildPhase section */")
    for phase_id, bfs in [
        (core_sources_phase, core_bf_ids),
        (widget_sources_phase, widget_bf_ids),
        (app_sources_phase, app_bf_ids),
    ]:
        lines.append(f"\t\t{phase_id} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (")
        for bf in bfs:
            lines.append(f"\t\t\t\t{bf},")
        lines.append("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};")
    lines.append("/* End PBXSourcesBuildPhase section */")
    lines.append("")

    # --- PBXTargetDependency ---
    lines.append("/* Begin PBXTargetDependency section */")
    for dep_id, tgt_id, proxy_id, name in [
        (dep_app_core_id, target_core_id, proxy_app_core_id, "MailPulseCore"),
        (dep_app_widget_id, target_widget_id, proxy_app_widget_id, "MailPulseWidget"),
        (dep_widget_core_id, target_core_id, proxy_widget_core_id, "MailPulseCore"),
    ]:
        lines.append(
            f"\t\t{dep_id} /* PBXTargetDependency */ = {{\n"
            f"\t\t\tisa = PBXTargetDependency;\n"
            f"\t\t\ttarget = {tgt_id} /* {name} */;\n"
            f"\t\t\ttargetProxy = {proxy_id} /* PBXContainerItemProxy */;\n"
            f"\t\t}};"
        )
    lines.append("/* End PBXTargetDependency section */")
    lines.append("")

    # --- XCBuildConfiguration ---
    def emit_cfg(cfg_id: str, name: str, settings: dict[str, str]) -> None:
        lines.append(f"\t\t{cfg_id} /* {name} */ = {{")
        lines.append("\t\t\tisa = XCBuildConfiguration;")
        lines.append("\t\t\tbuildSettings = {")
        for k, v in settings.items():
            lines.append(f"\t\t\t\t{k} = {q(v)};")
        lines.append("\t\t\t};")
        lines.append(f"\t\t\tname = {name};")
        lines.append("\t\t};")

    proj_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "ARCHS": "$(ARCHS_STANDARD)",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Manual",
        "CODE_SIGNING_REQUIRED": "NO",
        "DEVELOPMENT_TEAM": "",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "MACOSX_DEPLOYMENT_TARGET": "14.0",
        "SDKROOT": "macosx",
        "SWIFT_EMIT_LOC_STRINGS": "NO",
        "SWIFT_VERSION": "5.0",
    }
    proj_debug = dict(proj_common, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    })
    proj_release = dict(proj_common, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "SWIFT_COMPILATION_MODE": "wholemodule",
    })

    core_settings = {
        "APPLICATION_EXTENSION_API_ONLY": "YES",
        "DEFINES_MODULE": "YES",
        "PRODUCT_MODULE_NAME": "MailPulseCore",
        "PRODUCT_NAME": "MailPulseCore",
        "SKIP_INSTALL": "YES",
    }

    widget_settings = {
        "APPLICATION_EXTENSION_API_ONLY": "YES",
        "CODE_SIGN_ENTITLEMENTS": "Widget/MailPulseWidget.entitlements",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Manual",
        "CODE_SIGNING_REQUIRED": "NO",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Widget/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks @executable_path/../../../../Frameworks",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.alexwei.mailpulse.widget",
        "PRODUCT_NAME": "MailPulseWidget",
        "SKIP_INSTALL": "YES",
    }

    app_settings = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_ENTITLEMENTS": "App/MailPulse.entitlements",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Manual",
        "CODE_SIGNING_REQUIRED": "NO",
        "COMBINE_HIDPI_IMAGES": "YES",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "App/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.alexwei.mailpulse",
        "PRODUCT_NAME": "MailPulse",
    }

    lines.append("/* Begin XCBuildConfiguration section */")
    emit_cfg(proj_cfg_debug_id, "Debug", proj_debug)
    emit_cfg(proj_cfg_release_id, "Release", proj_release)
    emit_cfg(core_cfg_debug_id, "Debug", core_settings)
    emit_cfg(core_cfg_release_id, "Release", core_settings)
    emit_cfg(widget_cfg_debug_id, "Debug", widget_settings)
    emit_cfg(widget_cfg_release_id, "Release", widget_settings)
    emit_cfg(app_cfg_debug_id, "Debug", app_settings)
    emit_cfg(app_cfg_release_id, "Release", app_settings)
    lines.append("/* End XCBuildConfiguration section */")
    lines.append("")

    # --- XCConfigurationList ---
    lines.append("/* Begin XCConfigurationList section */")
    for cfg_list_id, label, dbg_id, rel_id, default_name in [
        (proj_cfg_list_id, 'Build configuration list for PBXProject "MailPulse"', proj_cfg_debug_id, proj_cfg_release_id, "Release"),
        (core_cfg_list_id, 'Build configuration list for PBXNativeTarget "MailPulseCore"', core_cfg_debug_id, core_cfg_release_id, "Release"),
        (widget_cfg_list_id, 'Build configuration list for PBXNativeTarget "MailPulseWidget"', widget_cfg_debug_id, widget_cfg_release_id, "Release"),
        (app_cfg_list_id, 'Build configuration list for PBXNativeTarget "MailPulse"', app_cfg_debug_id, app_cfg_release_id, "Release"),
    ]:
        lines.append(
            f"\t\t{cfg_list_id} /* {label} */ = {{\n"
            f"\t\t\tisa = XCConfigurationList;\n"
            f"\t\t\tbuildConfigurations = (\n"
            f"\t\t\t\t{dbg_id} /* Debug */,\n"
            f"\t\t\t\t{rel_id} /* Release */,\n"
            f"\t\t\t);\n"
            f"\t\t\tdefaultConfigurationIsVisible = 0;\n"
            f"\t\t\tdefaultConfigurationName = {default_name};\n"
            f"\t\t}};"
        )
    lines.append("/* End XCConfigurationList section */")
    lines.append("\t};")
    lines.append(f"\trootObject = {root_project_id} /* Project object */;")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def build_xcscheme() -> str:
    target_app_id = make_id("TARGET::MailPulse")
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_app_id}"
               BuildableName = "MailPulse.app"
               BlueprintName = "MailPulse"
               ReferencedContainer = "container:MailPulse.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_app_id}"
            BuildableName = "MailPulse.app"
            BlueprintName = "MailPulse"
            ReferencedContainer = "container:MailPulse.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_app_id}"
            BuildableName = "MailPulse.app"
            BlueprintName = "MailPulse"
            ReferencedContainer = "container:MailPulse.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def main() -> None:
    XCODEPROJ.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)
    (XCODEPROJ / "project.pbxproj").write_text(build_pbxproj(), encoding="utf-8")
    (SCHEMES_DIR / "MailPulse.xcscheme").write_text(build_xcscheme(), encoding="utf-8")
    print(f"Generated {XCODEPROJ / 'project.pbxproj'} and MailPulse.xcscheme")


if __name__ == "__main__":
    main()
