#!/usr/bin/env python3
# 生成 ADBHelper.xcodeproj/project.pbxproj
import os

ROOT = "/home/user/Doubao/chats/38461464224293378/ADBHelper"
SRC = os.path.join(ROOT, "ADBHelper")
OUT = os.path.join(ROOT, "ADBHelper.xcodeproj", "project.pbxproj")

root_files = ["ADBHelperApp.swift", "AppModel.swift", "Models.swift"]
groups = {
    "ADB": ["ADBWire.swift", "ADBError.swift", "TCPClient.swift", "ADBKey.swift",
            "ADBEngine.swift", "ADBCommands.swift", "AppNameMap.swift"],
    "UI": ["RootView.swift", "ConnectView.swift", "AppsView.swift",
           "AppDetailView.swift", "TerminalView.swift"],
}


_UID_CACHE = {}


def uid(tag, index):
    """生成 24 位十六进制 ID（pbxproj 要求），同一个 (tag,index) 始终返回同一个值"""
    key = (tag, index)
    if key not in _UID_CACHE:
        serial = len(_UID_CACHE) + 1
        _UID_CACHE[key] = "A1B2C3D4" + format(serial, "016X")
    return _UID_CACHE[key]


def q(value):
    """pbxproj 字符串：需要时加引号"""
    if value == "":
        return '""'
    safe = all(c.isalnum() or c in "_$./" for c in value)
    if safe and not value[0].isdigit():
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


BUILD_FILE = {}


def build_file_uid(name):
    return BUILD_FILE[name]


def file_ref_uid(name):
    return uid("F", list(BUILD_FILE.keys()).index(name))


PROJECT = uid("P", 0)
TARGET = uid("T", 0)
MAIN_GROUP = uid("G", 0)
SRC_GROUP = uid("G", 1)
PRODUCTS_GROUP = uid("G", 2)
APP_REF = uid("R", 0)
SOURCES_PHASE = uid("S", 0)
FRAMEWORKS_PHASE = uid("S", 1)
RESOURCES_PHASE = uid("S", 2)
PROJECT_CONFIG_LIST = uid("C", 0)
TARGET_CONFIG_LIST = uid("C", 1)
PROJECT_DEBUG = uid("B", 0)
PROJECT_RELEASE = uid("B", 1)
TARGET_DEBUG = uid("B", 2)
TARGET_RELEASE = uid("B", 3)

ordered = root_files + groups["ADB"] + groups["UI"]
for i, name in enumerate(ordered):
    BUILD_FILE[name] = uid("B", 100 + i)

lines = []
add = lines.append

add("// !$*UTF8*$!")
add("{")
add("\tarchiveVersion = 1;")
add("\tclasses = {")
add("\t};")
add("\tobjectVersion = 56;")
add("\tobjects = {")
add("")

# PBXBuildFile
add("/* Begin PBXBuildFile section */")
for name in ordered:
    add(f"\t\t{BUILD_FILE[name]} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_ref_uid(name)} /* {name} */; }};")
add("/* End PBXBuildFile section */")
add("")

# PBXFileReference
add("/* Begin PBXFileReference section */")
for name in ordered:
    add(f"\t\t{file_ref_uid(name)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(name)}; sourceTree = \"<group>\"; }};")
add(f"\t\t{APP_REF} /* ADBHelper.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = ADBHelper.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
add("/* End PBXFileReference section */")
add("")

# PBXFrameworksBuildPhase
add("/* Begin PBXFrameworksBuildPhase section */")
add(f"\t\t{FRAMEWORKS_PHASE} /* Frameworks */ = {{")
add("\t\t\tisa = PBXFrameworksBuildPhase;")
add("\t\t\tbuildActionMask = 2147483647;")
add("\t\t\tfiles = (")
add("\t\t\t);")
add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
add("\t\t};")
add("/* End PBXFrameworksBuildPhase section */")
add("")

# PBXGroup
add("/* Begin PBXGroup section */")
add(f"\t\t{MAIN_GROUP} = {{")
add("\t\t\tisa = PBXGroup;")
add("\t\t\tchildren = (")
add(f"\t\t\t\t{SRC_GROUP} /* ADBHelper */,")
add(f"\t\t\t\t{PRODUCTS_GROUP} /* Products */,")
add("\t\t\t);")
add("\t\t\tsourceTree = \"<group>\";")
add("\t\t};")

add(f"\t\t{SRC_GROUP} /* ADBHelper */ = {{")
add("\t\t\tisa = PBXGroup;")
add("\t\t\tchildren = (")
for name in root_files:
    add(f"\t\t\t\t{file_ref_uid(name)} /* {name} */,")
for index, (group_name, files) in enumerate(groups.items()):
    add(f"\t\t\t\t{uid('G', 10 + index)} /* {group_name} */,")
add("\t\t\t);")
add("\t\t\tpath = ADBHelper;")
add("\t\t\tsourceTree = \"<group>\";")
add("\t\t};")

for index, (group_name, files) in enumerate(groups.items()):
    add(f"\t\t{uid('G', 10 + index)} /* {group_name} */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    for name in files:
        add(f"\t\t\t\t{file_ref_uid(name)} /* {name} */,")
    add("\t\t\t);")
    add(f"\t\t\tpath = {group_name};")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")

add(f"\t\t{PRODUCTS_GROUP} /* Products */ = {{")
add("\t\t\tisa = PBXGroup;")
add("\t\t\tchildren = (")
add(f"\t\t\t\t{APP_REF} /* ADBHelper.app */,")
add("\t\t\t);")
add("\t\t\tname = Products;")
add("\t\t\tsourceTree = \"<group>\";")
add("\t\t};")
add("/* End PBXGroup section */")
add("")

# PBXNativeTarget
add("/* Begin PBXNativeTarget section */")
add(f"\t\t{TARGET} /* ADBHelper */ = {{")
add("\t\t\tisa = PBXNativeTarget;")
add(f"\t\t\tbuildConfigurationList = {TARGET_CONFIG_LIST} /* Build configuration list for PBXNativeTarget \"ADBHelper\" */;")
add("\t\t\tbuildPhases = (")
add(f"\t\t\t\t{SOURCES_PHASE} /* Sources */,")
add(f"\t\t\t\t{FRAMEWORKS_PHASE} /* Frameworks */,")
add(f"\t\t\t\t{RESOURCES_PHASE} /* Resources */,")
add("\t\t\t);")
add("\t\t\tbuildRules = (")
add("\t\t\t);")
add("\t\t\tdependencies = (")
add("\t\t\t);")
add("\t\t\tname = ADBHelper;")
add("\t\t\tproductName = ADBHelper;")
add(f"\t\t\tproductReference = {APP_REF} /* ADBHelper.app */;")
add("\t\t\tproductType = \"com.apple.product-type.application\";")
add("\t\t};")
add("/* End PBXNativeTarget section */")
add("")

# PBXProject
add("/* Begin PBXProject section */")
add(f"\t\t{PROJECT} /* Project object */ = {{")
add("\t\t\tisa = PBXProject;")
add("\t\t\tattributes = {")
add("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
add("\t\t\t\tLastSwiftUpdateCheck = 1500;")
add("\t\t\t\tLastUpgradeCheck = 1500;")
add("\t\t\t\tTargetAttributes = {")
add(f"\t\t\t\t\t{TARGET} = {{")
add("\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;")
add("\t\t\t\t\t};")
add("\t\t\t\t};")
add("\t\t\t};")
add(f"\t\t\tbuildConfigurationList = {PROJECT_CONFIG_LIST} /* Build configuration list for PBXProject \"ADBHelper\" */;")
add("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
add("\t\t\tdevelopmentRegion = en;")
add("\t\t\thasScannedForEncodings = 0;")
add("\t\t\tknownRegions = (")
add("\t\t\t\ten,")
add("\t\t\t\tBase,")
add("\t\t\t);")
add(f"\t\t\tmainGroup = {MAIN_GROUP};")
add(f"\t\t\tproductRefGroup = {PRODUCTS_GROUP} /* Products */;")
add("\t\t\tprojectDirPath = \"\";")
add("\t\t\tprojectRoot = \"\";")
add("\t\t\ttargets = (")
add(f"\t\t\t\t{TARGET} /* ADBHelper */,")
add("\t\t\t);")
add("\t\t};")
add("/* End PBXProject section */")
add("")

# Resources
add("/* Begin PBXResourcesBuildPhase section */")
add(f"\t\t{RESOURCES_PHASE} /* Resources */ = {{")
add("\t\t\tisa = PBXResourcesBuildPhase;")
add("\t\t\tbuildActionMask = 2147483647;")
add("\t\t\tfiles = (")
add("\t\t\t);")
add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
add("\t\t};")
add("/* End PBXResourcesBuildPhase section */")
add("")

# Sources
add("/* Begin PBXSourcesBuildPhase section */")
add(f"\t\t{SOURCES_PHASE} /* Sources */ = {{")
add("\t\t\tisa = PBXSourcesBuildPhase;")
add("\t\t\tbuildActionMask = 2147483647;")
add("\t\t\tfiles = (")
for name in ordered:
    add(f"\t\t\t\t{BUILD_FILE[name]} /* {name} in Sources */,")
add("\t\t\t);")
add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
add("\t\t};")
add("/* End PBXSourcesBuildPhase section */")
add("")

project_common = [
    "ALWAYS_SEARCH_USER_PATHS = NO;",
    "CLANG_ANALYZER_NONNULL = YES;",
    "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION = YES_AGGRESSIVE;",
    "CLANG_CXX_LANGUAGE_STANDARD = \"gnu++20\";",
    "CLANG_ENABLE_MODULES = YES;",
    "CLANG_ENABLE_OBJC_ARC = YES;",
    "CLANG_WARN_BOOL_CONVERSION = YES;",
    "CLANG_WARN_CONSTANT_CONVERSION = YES;",
    "CLANG_WARN_EMPTY_BODY = YES;",
    "CLANG_WARN_ENUM_CONVERSION = YES;",
    "CLANG_WARN_INT_CONVERSION = YES;",
    "CLANG_WARN_UNREACHABLE_CODE = YES;",
    "COPY_PHASE_STRIP = NO;",
    "ENABLE_STRICT_OBJC_MSGSEND = YES;",
    "GCC_C_LANGUAGE_STANDARD = gnu17;",
    "GCC_NO_COMMON_BLOCKS = YES;",
    "GCC_WARN_64_TO_32_BIT_CONVERSION = YES;",
    "GCC_WARN_UNDECLARED_SELECTOR = YES;",
    "GCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;",
    "GCC_WARN_UNUSED_FUNCTION = YES;",
    "GCC_WARN_UNUSED_VARIABLE = YES;",
    "IPHONEOS_DEPLOYMENT_TARGET = 16.0;",
    "MTL_FAST_MATH = YES;",
    "SDKROOT = iphoneos;",
]

target_common = [
    "CODE_SIGN_STYLE = Automatic;",
    "CURRENT_PROJECT_VERSION = 1;",
    "GENERATE_INFOPLIST_FILE = YES;",
    "INFOPLIST_KEY_CFBundleDisplayName = \"ADB助手\";",
    "INFOPLIST_KEY_NSLocalNetworkUsageDescription = \"需要访问局域网，以连接手机上的 ADB 调试服务\";",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;",
    "INFOPLIST_KEY_UILaunchScreen_Generation = YES;",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\";",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\";",
    "LD_RUNPATH_SEARCH_PATHS = (",
    "\t\"$(inherited)\",",
    "\t\"@executable_path/Frameworks\",",
    ");",
    "MARKETING_VERSION = 1.0;",
    "PRODUCT_BUNDLE_IDENTIFIER = com.doubao.adbhelper;",
    "PRODUCT_NAME = \"$(TARGET_NAME)\";",
    "SWIFT_EMIT_LOC_STRINGS = YES;",
    "SWIFT_VERSION = 5.0;",
    "TARGETED_DEVICE_FAMILY = \"1,2\";",
]

project_debug = project_common + [
    "DEBUG_INFORMATION_FORMAT = dwarf;",
    "ENABLE_TESTABILITY = YES;",
    "GCC_DYNAMIC_NO_PIC = NO;",
    "GCC_OPTIMIZATION_LEVEL = 0;",
    "GCC_PREPROCESSOR_DEFINITIONS = (",
    "\t\"DEBUG=1\",",
    "\t\"$(inherited)\",",
    ");",
    "MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;",
    "ONLY_ACTIVE_ARCH = YES;",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;",
    "SWIFT_OPTIMIZATION_LEVEL = \"-Onone\";",
]

project_release = project_common + [
    "DEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\";",
    "ENABLE_NS_ASSERTIONS = NO;",
    "MTL_ENABLE_DEBUG_INFO = NO;",
    "SWIFT_COMPILATION_MODE = wholemodule;",
    "VALIDATE_PRODUCT = YES;",
]


def emit_config(identifier, name, settings):
    add(f"\t\t{identifier} /* {name} */ = {{")
    add("\t\t\tisa = XCBuildConfiguration;")
    add("\t\t\tbuildSettings = {")
    for setting in settings:
        add("\t\t\t\t" + setting)
    add("\t\t\t};")
    add(f"\t\t\tname = {name};")
    add("\t\t};")


add("/* Begin XCBuildConfiguration section */")
emit_config(PROJECT_DEBUG, "Debug", project_debug)
emit_config(PROJECT_RELEASE, "Release", project_release)
emit_config(TARGET_DEBUG, "Debug", target_common)
emit_config(TARGET_RELEASE, "Release", target_common)
add("/* End XCBuildConfiguration section */")
add("")

add("/* Begin XCConfigurationList section */")
add(f"\t\t{PROJECT_CONFIG_LIST} /* Build configuration list for PBXProject \"ADBHelper\" */ = {{")
add("\t\t\tisa = XCConfigurationList;")
add("\t\t\tbuildConfigurations = (")
add(f"\t\t\t\t{PROJECT_DEBUG} /* Debug */,")
add(f"\t\t\t\t{PROJECT_RELEASE} /* Release */,")
add("\t\t\t);")
add("\t\t\tdefaultConfigurationIsVisible = 0;")
add("\t\t\tdefaultConfigurationName = Release;")
add("\t\t};")
add(f"\t\t{TARGET_CONFIG_LIST} /* Build configuration list for PBXNativeTarget \"ADBHelper\" */ = {{")
add("\t\t\tisa = XCConfigurationList;")
add("\t\t\tbuildConfigurations = (")
add(f"\t\t\t\t{TARGET_DEBUG} /* Debug */,")
add(f"\t\t\t\t{TARGET_RELEASE} /* Release */,")
add("\t\t\t);")
add("\t\t\tdefaultConfigurationIsVisible = 0;")
add("\t\t\tdefaultConfigurationName = Release;")
add("\t\t};")
add("/* End XCConfigurationList section */")
add("\t};")
add(f"\trootObject = {PROJECT} /* Project object */;")
add("}")

os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

print("written:", OUT, len(lines), "lines")
