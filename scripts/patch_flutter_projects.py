#!/usr/bin/env python3
"""CI 生成 Flutter android/ 与 windows/ 骨架后的注入脚本：
1. Android: 替换 MainActivity.kt / 写入 KomiMedia.kt & KomiService.kt
2. Android: 注入 AndroidManifest.xml 权限、中文应用名、KomiService 注册
3. Android: 配置 build.gradle.kts（applicationId、minSdk=24、signingConfigs 从 KS_PATH 读取、关闭 proguard/shrinkResources 防冲突）
4. Android: 还原原版启动图标（native_android/res_backup）
5. Windows: 修改应用标题、注入原版 .ico 图标
"""
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLATFORM = sys.argv[1] if len(sys.argv) > 1 else "all"


def patch_android():
    android_dir = ROOT / "android"
    if not android_dir.exists():
        raise RuntimeError("android/ directory not found; run flutter create first")

    # 1. 复制 Kotlin 原生代码并清理 flutter create 生成的默认包目录
    stale_kt_dir = android_dir / "app" / "src" / "main" / "kotlin" / "ai" / "ikunattacker" / "ikun_workbench"
    if stale_kt_dir.exists():
        shutil.rmtree(stale_kt_dir)
    kt_dir = android_dir / "app" / "src" / "main" / "kotlin" / "ai" / "ikunattacker" / "ikunwb"
    kt_dir.mkdir(parents=True, exist_ok=True)
    for name in ("MainActivity.kt", "KomiMedia.kt", "KomiService.kt", "KomiBatch.kt"):
        shutil.copy2(ROOT / "native_android" / name, kt_dir / name)
    print("Kotlin native bridge copied [OK]")

    # 2. 更新 AndroidManifest.xml
    manifest_path = android_dir / "app" / "src" / "main" / "AndroidManifest.xml"
    mf = manifest_path.read_text(encoding="utf-8")

    perms = [
        '<uses-permission android:name="android.permission.INTERNET" />',
        '<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />',
        '<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />',
        '<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />',
        '<uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />',
        '<uses-permission android:name="android.permission.WAKE_LOCK" />',
        '<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />',
        '<uses-permission android:name="android.permission.SCHEDULE_EXACT_ALARM" />',
        '<uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" />',
        '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28" />',
    ]
    missing_perms = "\n    ".join(p for p in perms if p not in mf)
    if missing_perms:
        mf = mf.replace("<application", f"    {missing_perms}\n    <application", 1)

    mf = re.sub(r'android:label="[^"]*"', 'android:label="ikun新媒体制作中心"', mf, count=1)
    if 'usesCleartextTraffic' not in mf:
        mf = mf.replace("<application", '<application\n        android:usesCleartextTraffic="true"', 1)

    service_decl = (
        '        <service\n'
        '            android:name=".KomiService"\n'
        '            android:exported="false"\n'
        '            android:foregroundServiceType="dataSync" />\n'
        '        <receiver\n'
        '            android:name=".BatchAlarmReceiver"\n'
        '            android:exported="false" />\n'
        '        <receiver\n'
        '            android:name=".BootReceiver"\n'
        '            android:exported="true">\n'
        '            <intent-filter>\n'
        '                <action android:name="android.intent.action.BOOT_COMPLETED" />\n'
        '            </intent-filter>\n'
        '        </receiver>\n'
    )
    if "KomiService" not in mf:
        mf = mf.replace("</application>", f"{service_decl}    </application>", 1)

    manifest_path.write_text(mf, encoding="utf-8")
    print("AndroidManifest.xml patched [OK]")

    # 3. 补丁 build.gradle.kts / build.gradle
    kts_path = android_dir / "app" / "build.gradle.kts"
    groovy_path = android_dir / "app" / "build.gradle"
    if kts_path.exists():
        src = kts_path.read_text(encoding="utf-8")
        src = re.sub(r'namespace\s*=\s*"[^"]+"', 'namespace = "ai.ikunattacker.ikunwb"', src)
        src = re.sub(r'applicationId\s*=\s*"[^"]+"', 'applicationId = "ai.ikunattacker.ikunwb"', src)
        src = re.sub(r'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = 24', src)
        src = re.sub(r'minSdk\s*=\s*\d+', 'minSdk = 24', src)
        # 注意：模板本身就含 "signingConfigs.getByName(\"debug\")"，
        # 不能用 "signingConfigs" 判断，否则 release 签名块永远不会被插入。
        if 'create("release")' not in src:
            signing_block = """    signingConfigs {
        create("release") {
            // 显式声明 v2 + v3 双签名块：v3 覆盖 API 28+，v2 覆盖 24-27。
            // 来源：Android 17 设备安装 2.0.45 报“缺乏开发者证书”，先排除签名方案单薄这一项。
            enableV2Signing = true
            enableV3Signing = true
            val ksPath = System.getenv("KS_PATH") ?: ""
            if (ksPath.isNotEmpty() && file(ksPath).exists()) {
                storeFile = file(ksPath)
                storePassword = System.getenv("KS_PASS") ?: ""
                keyAlias = System.getenv("KS_ALIAS") ?: "ikun"
                keyPassword = System.getenv("KS_PASS") ?: ""
            }
        }
    }

"""
            if "    buildTypes {" in src:
                src = src.replace("    buildTypes {", signing_block + "    buildTypes {", 1)
            else:
                raise RuntimeError("buildTypes block not found in app/build.gradle.kts")
        if 'signingConfigs.getByName("debug")' in src:
            src = src.replace(
                'signingConfig = signingConfigs.getByName("debug")',
                'val ksPath = System.getenv("KS_PATH") ?: ""\n'
                '            signingConfig = if (ksPath.isNotEmpty() && file(ksPath).exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")',
            )
        if "isMinifyEnabled" not in src:
            src = src.replace(
                "        release {",
                "        release {\n            isMinifyEnabled = false\n            isShrinkResources = false",
                1,
            )
        kts_path.write_text(src, encoding="utf-8")
        print("app/build.gradle.kts patched [OK]")
    elif groovy_path.exists():
        src = groovy_path.read_text(encoding="utf-8")
        src = re.sub(r'applicationId\s+"[^"]+"', 'applicationId "ai.ikunattacker.ikunwb"', src)
        src = re.sub(r'minSdk\s+flutter\.minSdkVersion', 'minSdk 24', src)
        groovy_path.write_text(src, encoding="utf-8")
        print("app/build.gradle patched [OK]")

    # 4. 还原原版图标资源
    backup_res = ROOT / "native_android" / "res_backup"
    target_res = android_dir / "app" / "src" / "main" / "res"
    if backup_res.exists():
        copied = 0
        for p in backup_res.rglob("*"):
            if p.is_file() and (
                p.name.startswith("ic_launcher")
                or p.parent.name.startswith("mipmap")
                or p.name == "ic_launcher_background.xml"
                or p.name == "ic_launcher_foreground.xml"
            ):
                rel = p.relative_to(backup_res)
                dst = target_res / rel
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(p, dst)
                copied += 1
        print(f"Android launcher icons restored [OK] ({copied} files)")


def patch_windows():
    win_dir = ROOT / "windows"
    if not win_dir.exists():
        raise RuntimeError("windows/ directory not found; run flutter create first")

    # 1. 图标
    ico_src = ROOT / "assets" / "icon" / "icon.ico"
    ico_dst = win_dir / "runner" / "resources" / "app_icon.ico"
    if ico_src.exists() and ico_dst.parent.exists():
        shutil.copy2(ico_src, ico_dst)
        print("Windows icon restored [OK]")

    # 2. 窗口标题 & 元信息
    #    坑：CI 的 windows-latest 是英文系统（CP1252），MSVC 读到「无 BOM 的 UTF-8
    #    源文件」时按本地代码页逐字节解析，`L"新媒体制作中心"` 会被解释成
    #    `L"æ–°åª'ä½"åˆ¶ä½œä¸­å¿ƒ"`，窗口标题栏就是这堆乱码。
    #    修法：以 UTF-8 **with BOM** 读写，MSVC 见到 EF BB BF 就强制按 UTF-8 解析。
    main_cpp = win_dir / "runner" / "main.cpp"
    if main_cpp.exists():
        s = main_cpp.read_text(encoding="utf-8-sig")
        already = "L\"ikun新媒体制作中心\"" in s
        s = s.replace('L"ikun_workbench"', 'L"ikun新媒体制作中心"')
        # 无论是否改动都带 BOM 写回：BOM 是 MSVC 按 UTF-8 解析的唯一依据
        main_cpp.write_text(s, encoding="utf-8-sig")
        print(
            "Windows window title "
            + ("verified (already injected)" if already else "injected")
            + " [UTF-8 BOM]"
        )

    rc_file = win_dir / "runner" / "Runner.rc"
    if rc_file.exists():
        s = rc_file.read_text(encoding="utf-8-sig", errors="ignore")
        already = "新媒体制作中心" in s
        if "code_page(65001)" not in s:
            s = "#pragma code_page(65001)\n" + s
        s = s.replace('"ikun_workbench"', '"ikun新媒体制作中心"')
        rc_file.write_text(s, encoding="utf-8-sig")
        print(
            "Windows RC strings "
            + ("verified (already injected)" if already else "injected")
            + " [UTF-8 BOM]"
        )

    # 3. CMakeLists.txt：MSVC 强制 UTF-8 + 打包 rust_core ikun_core.dll
    cmake_path = win_dir / "CMakeLists.txt"
    if cmake_path.exists():
        c = cmake_path.read_text(encoding="utf-8")
        # 与 BOM 双保险：显式告诉 MSVC 所有源文件按 UTF-8 解析，
        # 覆盖将来可能新增的其它含中文源文件，不依赖文件是否带 BOM。
        cmake_anchor = "target_compile_features(${TARGET} PUBLIC cxx_std_17)"
        if "/utf-8" not in c and cmake_anchor in c:
            c = c.replace(
                cmake_anchor,
                cmake_anchor + "\n  target_compile_options(${TARGET} PRIVATE /utf-8)",
                1,
            )
            print("Windows CMakeLists.txt MSVC /utf-8 flag injected [OK]")
        dll_block = """
# Bundle Rust native HTTP/Proxy core DLL
set(IKUN_CORE_DLL "${CMAKE_CURRENT_SOURCE_DIR}/../rust_core/target/x86_64-pc-windows-msvc/release/ikun_core.dll")
if(EXISTS "${IKUN_CORE_DLL}")
  install(FILES "${IKUN_CORE_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
endif()
"""
        if "IKUN_CORE_DLL" not in c:
            c = c + "\n" + dll_block
            cmake_path.write_text(c, encoding="utf-8")
            print("Windows CMakeLists.txt ikun_core.dll bundle rule injected [OK]")


if __name__ == "__main__":
    if PLATFORM in ("all", "android"):
        patch_android()
    if PLATFORM in ("all", "windows"):
        patch_windows()
