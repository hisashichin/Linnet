#!/usr/bin/env python3
"""Regenerate the checked-in Xcode project using only the Python standard library."""
from pathlib import Path
from hashlib import sha1
import json

ROOT = Path(__file__).resolve().parent.parent
objects = {}


def identifier(key):
    return sha1(key.encode()).hexdigest()[:24].upper()


def add(key, isa, **fields):
    value = identifier(key)
    objects[value] = dict(isa=isa, **fields)
    return value


def render(value, indent=0):
    tabs = "\t" * indent
    if isinstance(value, dict):
        lines = ["{"]
        for key, item in value.items():
            lines.append(f"{tabs}\t{json.dumps(key)} = {render(item, indent + 1)};")
        return "\n".join(lines + [tabs + "}"])
    if isinstance(value, list):
        return "(\n" + "".join(f"{tabs}\t{render(item, indent + 1)},\n" for item in value) + tabs + ")"
    return json.dumps(value, ensure_ascii=False)


def file(path, file_type=None):
    file_type = file_type or ("sourcecode.metal" if path.endswith(".metal") else "sourcecode.swift")
    return add("file:" + path, "PBXFileReference", lastKnownFileType=file_type, path=path, sourceTree="SOURCE_ROOT")


def build_file(key, **fields):
    return add("build:" + key, "PBXBuildFile", **fields)


app_paths = sorted(str(p.relative_to(ROOT)) for pattern in ("*.swift", "*.metal") for p in (ROOT / "Sources/LinnetApp").rglob(pattern))
core_paths = sorted(str(p.relative_to(ROOT)) for p in (ROOT / "Sources/LinnetCore").rglob("*.swift"))
test_paths = sorted(str(p.relative_to(ROOT)) for p in (ROOT / "Tests/LinnetCoreTests").glob("*.swift"))
app_sources = [file(path) for path in app_paths]
core_sources = [file(path) for path in core_paths]
test_sources = [file(path) for path in test_paths]
presentation_paths = sorted(str(p.relative_to(ROOT)) for p in (ROOT / "Tests/LinnetPresentationTests").glob("*.swift"))
# Sparkle is the app's alone: the tests give `AppUpdates` an engine of their own.
presentation_app_paths = [path for path in app_paths if not path.endswith(("LinnetApp.swift", "SparkleUpdates.swift"))]
presentation_sources = [file(path) for path in presentation_paths]
package = add("local-package", "XCLocalSwiftPackageReference", relativePath=".")
sparkle = add("sparkle-package", "XCRemoteSwiftPackageReference", repositoryURL="https://github.com/sparkle-project/Sparkle",
              requirement={"kind": "exactVersion", "version": "2.11.0"})
sparkle_product = add("sparkle-product", "XCSwiftPackageProductDependency", package=sparkle, productName="Sparkle")
core_product = add("core-product", "XCSwiftPackageProductDependency", package=package, productName="LinnetCore")
app_product = add("app-product", "PBXFileReference", explicitFileType="wrapper.application",
                  includeInIndex="0", path="Linnet.app", sourceTree="BUILT_PRODUCTS_DIR")
tests_product = add("tests-product", "PBXFileReference", explicitFileType="wrapper.cfbundle",
                    includeInIndex="0", path="LinnetCoreTests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
presentation_product = add("presentation-product", "PBXFileReference", explicitFileType="wrapper.cfbundle", includeInIndex="0", path="LinnetPresentationTests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
localization = file("Sources/LinnetApp/Resources/zh-Hans.lproj/Localizable.strings", "text.plist.strings")
objects[localization]["name"] = "zh-Hans"
resources = add("localizations", "PBXVariantGroup", children=[localization], name="Localizable.strings", sourceTree="<group>")
# What macOS says for the app when it asks whether a card may be read: in the system's words, so in files of its own.
info_strings = []
for language in ["zh-Hans", "en", "ja"]:
    info_strings.append(file(f"Sources/LinnetApp/Resources/{language}.lproj/InfoPlist.strings", "text.plist.strings"))
    objects[info_strings[-1]]["name"] = language
info_localizations = add("info-localizations", "PBXVariantGroup", children=info_strings, name="InfoPlist.strings", sourceTree="<group>")
map_resource = file("Sources/LinnetApp/Resources/world-regions.json", "text.json")
province_resource = file("Sources/LinnetApp/Resources/world-provinces.json", "text.json")
translations = file("Sources/LinnetApp/Resources/Translations.json", "text.json")
app_icon = file("Sources/LinnetApp/Resources/AppIcon.icon", "folder.iconcomposer.icon")
navigation_icons = file("Sources/LinnetApp/Resources/NavigationIcons.xcassets", "folder.assetcatalog")
lucide_license = file("Sources/LinnetApp/Resources/Lucide-LICENSE.txt", "text")
red_list_resource = file("Sources/LinnetApp/Resources/red-list-birds.json", "text.json")
region_resource = file("Sources/LinnetApp/Resources/region-species.json", "text.json")
iucn_license = file("Sources/LinnetApp/Resources/IUCN-LICENSE.txt", "text")
birdtrace_license = file("Sources/LinnetApp/Resources/BirdTrace-LICENSE.txt", "text")
sparkle_license = file("Sources/LinnetApp/Resources/Sparkle-LICENSE.txt", "text")
info = file("Sources/LinnetApp/Resources/Info.plist", "text.plist.xml")
app_group = add("app-group", "PBXGroup", children=app_sources + [resources, info_localizations, map_resource, province_resource, translations, app_icon, navigation_icons, lucide_license, red_list_resource, region_resource, iucn_license, birdtrace_license, sparkle_license, info], name="LinnetApp", sourceTree="<group>")
core_group = add("core-group", "PBXGroup", children=core_sources, name="LinnetCore", sourceTree="<group>")
test_group = add("test-group", "PBXGroup", children=test_sources + presentation_sources, name="Tests", sourceTree="<group>")
docs = [file(name, "net.daringfireball.markdown") for name in
        ["README.md", "CHANGELOG.md", "Docs/ARCHITECTURE.md", "Docs/DATA_MODEL.md", "Docs/UI_DESIGN_SYSTEM.md", "Docs/MAP_DATA.md"]]
docs_group = add("docs-group", "PBXGroup", children=docs, name="Documentation", sourceTree="<group>")
products_group = add("products-group", "PBXGroup", children=[app_product, tests_product, presentation_product], name="Products", sourceTree="<group>")
root_group = add("root-group", "PBXGroup", children=[app_group, core_group, test_group, docs_group,
                 file("Package.swift"), products_group], sourceTree="<group>")

app_source_phase = add("app-sources", "PBXSourcesBuildPhase", buildActionMask="2147483647",
                       files=[build_file(path, fileRef=ref) for path, ref in zip(app_paths, app_sources)], runOnlyForDeploymentPostprocessing="0")
tests_source_phase = add("test-sources", "PBXSourcesBuildPhase", buildActionMask="2147483647",
                         files=[build_file(path, fileRef=ref) for path, ref in zip(test_paths, test_sources)], runOnlyForDeploymentPostprocessing="0")
presentation_phase = add("presentation-sources", "PBXSourcesBuildPhase", buildActionMask="2147483647", files=[build_file("presentation:" + path, fileRef=file(path)) for path in presentation_app_paths + presentation_paths], runOnlyForDeploymentPostprocessing="0")
presentation_frameworks = add("presentation-frameworks", "PBXFrameworksBuildPhase", buildActionMask="2147483647", files=[build_file("presentation-core", productRef=core_product)], runOnlyForDeploymentPostprocessing="0")
app_framework_phase = add("app-frameworks", "PBXFrameworksBuildPhase", buildActionMask="2147483647",
                          files=[build_file("app-core", productRef=core_product), build_file("app-sparkle", productRef=sparkle_product)], runOnlyForDeploymentPostprocessing="0")
tests_framework_phase = add("test-frameworks", "PBXFrameworksBuildPhase", buildActionMask="2147483647",
                            files=[build_file("test-core", productRef=core_product)], runOnlyForDeploymentPostprocessing="0")
resource_phase = add("app-resources", "PBXResourcesBuildPhase", buildActionMask="2147483647",
                     files=[build_file("localizations", fileRef=resources), build_file("info-localizations", fileRef=info_localizations), build_file("world-map", fileRef=map_resource), build_file("world-provinces", fileRef=province_resource), build_file("translations", fileRef=translations), build_file("app-icon", fileRef=app_icon), build_file("navigation-icons", fileRef=navigation_icons), build_file("lucide-license", fileRef=lucide_license), build_file("avilist-iucn", fileRef=red_list_resource), build_file("region-species", fileRef=region_resource), build_file("avilist-license", fileRef=iucn_license), build_file("birdtrace-license", fileRef=birdtrace_license), build_file("sparkle-license", fileRef=sparkle_license)], runOnlyForDeploymentPostprocessing="0")

# The bird model (LocalModels/BirdTrace, about 108 MB, CC BY-NC, kept out of Git) goes inside the app when this machine has
# it; without it the app still builds, and looks for a model chosen by hand.
bird_model_phase = add("app-bird-model", "PBXShellScriptBuildPhase", buildActionMask="2147483647", files=[],
                       inputPaths=[], outputPaths=[], name="Bundle bird model", alwaysOutOfDate="1",
                       runOnlyForDeploymentPostprocessing="0", shellPath="/bin/sh",
                       shellScript=(
                           'MODEL="$SRCROOT/LocalModels/BirdTrace"\n'
                           'DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/BirdTrace"\n'
                           'if [ -d "$MODEL/BirdTrace.mlmodelc" ] && [ -f "$MODEL/species.json" ] && [ -f "$MODEL/manifest.json" ]; then\n'
                           '  mkdir -p "$DEST" && rsync -a --delete "$MODEL/" "$DEST/"\n'
                           'else\n'
                           '  echo "warning: LocalModels/BirdTrace not found; the app is built without its bird model"\n'
                           'fi\n'))


def configurations(prefix, common, debug=None, release=None):
    result = []
    for name, extra in [("Debug", debug or {}), ("Release", release or {})]:
        result.append(add(prefix + name, "XCBuildConfiguration", buildSettings={**common, **extra}, name=name))
    return add(prefix + "-configs", "XCConfigurationList", buildConfigurations=result,
               defaultConfigurationIsVisible="0", defaultConfigurationName="Release")


project_configs = configurations("project", {
    "MACOSX_DEPLOYMENT_TARGET": "26.0", "SDKROOT": "macosx", "SWIFT_VERSION": "6.0",
    "SWIFT_STRICT_CONCURRENCY": "complete", "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES", "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES", "GCC_WARN_UNUSED_VARIABLE": "YES",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES", "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CODE_SIGN_STYLE": "Automatic", "CODE_SIGN_IDENTITY": "-",
}, {"DEBUG_INFORMATION_FORMAT": "dwarf", "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)", "ENABLE_TESTABILITY": "YES",
    "ONLY_ACTIVE_ARCH": "YES"},
   {"DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_OPTIMIZATION_LEVEL": "-O"})
app_configs = configurations("app", {
    "PRODUCT_NAME": "Linnet", "PRODUCT_BUNDLE_IDENTIFIER": "org.natureatlasstudio.mac",
    "INFOPLIST_FILE": "Sources/LinnetApp/Resources/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
    "ENABLE_APP_SANDBOX": "NO", "ENABLE_HARDENED_RUNTIME": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
    "COMBINE_HIDPI_IMAGES": "YES", "SWIFT_EMIT_LOC_STRINGS": "NO",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "NO",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    # The bird model phase reads LocalModels from the source folder.
    "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
})
tests_configs = configurations("test", {
    "PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": "org.natureatlasstudio.coretests",
    "GENERATE_INFOPLIST_FILE": "YES", "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@loader_path/../Frameworks"],
})
app_target = add("app-target", "PBXNativeTarget", buildConfigurationList=app_configs,
                 buildPhases=[app_source_phase, app_framework_phase, resource_phase, bird_model_phase], buildRules=[], dependencies=[],
                 name="Linnet", packageProductDependencies=[core_product, sparkle_product],
                 productName="Linnet", productReference=app_product, productType="com.apple.product-type.application")
test_target = add("tests-target", "PBXNativeTarget", buildConfigurationList=tests_configs,
                  buildPhases=[tests_source_phase, tests_framework_phase], buildRules=[], dependencies=[],
                  name="LinnetCoreTests", packageProductDependencies=[core_product],
                  productName="LinnetCoreTests", productReference=tests_product, productType="com.apple.product-type.bundle.unit-test")
presentation_configs = configurations("presentation-test", {
    "PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": "org.natureatlasstudio.presentationtests",
    "GENERATE_INFOPLIST_FILE": "YES", "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@loader_path/../Frameworks"],
})
presentation_target = add("presentation-target", "PBXNativeTarget", buildConfigurationList=presentation_configs,
                          buildPhases=[presentation_phase, presentation_frameworks], buildRules=[], dependencies=[],
                          name="LinnetPresentationTests", packageProductDependencies=[core_product], productName="LinnetPresentationTests",
                          productReference=presentation_product, productType="com.apple.product-type.bundle.unit-test")
project = add("project", "PBXProject", attributes={
    "BuildIndependentTargetsInParallel": "YES", "LastSwiftUpdateCheck": "2700", "LastUpgradeCheck": "2700",
    "TargetAttributes": {app_target: {"CreatedOnToolsVersion": "27.1"}, test_target: {"CreatedOnToolsVersion": "27.1"}}
}, buildConfigurationList=project_configs, compatibilityVersion="Xcode 14.0", developmentRegion="zh-Hans",
   hasScannedForEncodings="0", knownRegions=["zh-Hans", "en", "ja", "Base"], mainGroup=root_group,
   packageReferences=[package, sparkle], productRefGroup=products_group, projectDirPath="", projectRoot="", targets=[app_target, test_target, presentation_target])
project_path = ROOT / "Linnet.xcodeproj"
project_path.mkdir(exist_ok=True)
(project_path / "project.pbxproj").write_text("// !$*UTF8*$!\n" + render({
    "archiveVersion": "1", "classes": {}, "objectVersion": "56", "objects": objects, "rootObject": project
}) + "\n")


def buildable(target, name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:Linnet.xcodeproj"/>'


app_ref = buildable(app_target, "Linnet", "Linnet.app")
test_ref = buildable(test_target, "LinnetCoreTests", "LinnetCoreTests.xctest")
presentation_ref = buildable(presentation_target, "LinnetPresentationTests", "LinnetPresentationTests.xctest")
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app_ref}</BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="NO">
    <Testables><TestableReference skipped="NO">{test_ref}</TestableReference><TestableReference skipped="NO" parallelizable="NO">{presentation_ref}</TestableReference></Testables>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable>
    <EnvironmentVariables>
      <EnvironmentVariable key="LINNET_LIBRARY_PATH" value="$(SRCROOT)/LocalLibraries/XcodeRun" isEnabled="YES"/>
    </EnvironmentVariables>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
scheme_path = project_path / "xcshareddata/xcschemes"
scheme_path.mkdir(parents=True, exist_ok=True)
(scheme_path / "Linnet.xcscheme").write_text(scheme)
print(f"Generated {project_path.name}: {len(app_paths)} app sources, {len(test_paths)} core test sources.")
