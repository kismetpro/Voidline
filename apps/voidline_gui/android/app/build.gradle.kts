import com.android.build.api.variant.FilterConfiguration

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("org.jlleitschuh.gradle.ktlint")
}

android {
    namespace = "io.github.kismetpro.voidline"
    compileSdk = 37
    buildToolsVersion = "37.0.0"
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Release stays on the public id. Local validation sets
        // VOIDLINE_ANDROID_APPLICATION_ID so a sideload does not replace it.
        val releaseApplicationId = "io.github.kismetpro.voidline"
        val requestedApplicationId =
            System.getenv("VOIDLINE_ANDROID_APPLICATION_ID")?.trim().orEmpty()
        if (requestedApplicationId.isNotEmpty()) {
            val applicationIdPattern =
                Regex("^[a-zA-Z][A-Za-z0-9_]*(\\.[a-zA-Z][A-Za-z0-9_]*)+$")
            if (!applicationIdPattern.matches(requestedApplicationId)) {
                throw GradleException(
                    "VOIDLINE_ANDROID_APPLICATION_ID is not an Android application id: $requestedApplicationId",
                )
            }
        }
        applicationId =
            requestedApplicationId.ifEmpty { releaseApplicationId }
        minSdk = 26
        // Target 37 requires an explicit local network permission flow for LAN proxies.
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    bundle {
        language {
            // Native notification/tile copy follows the in-app locale picker,
            // so every supported resource must remain in the base install.
            enableSplit = false
        }
    }

    signingConfigs {
        create("release") {
            val keystorePath = System.getenv("VOIDLINE_ANDROID_KEYSTORE")
            if (keystorePath != null) {
                storeFile = file(keystorePath)
                storePassword = System.getenv("VOIDLINE_ANDROID_STORE_PASSWORD")
                keyAlias = System.getenv("VOIDLINE_ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("VOIDLINE_ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            ndk {
                debugSymbolLevel = "NONE"
            }
        }
    }

    // Keep LAN proxies and background reconnects working until we handle
    // Android 17's local network permission. Revisit on either SDK change.
    val deferLocalNetworkPermission = compileSdk == 37 && defaultConfig.targetSdk == 36
    lint {
        warningsAsErrors = true
        checkReleaseBuilds = true
        abortOnError = true
        if (deferLocalNetworkPermission) {
            disable += "OldTargetApi"
        }
        // Flutter rewrites the ignored local.properties file with ordinary
        // Windows paths. It is consumed correctly by Gradle and is not a
        // distributable project resource.
        disable += "PropertyEscape"
    }

    dependenciesInfo {
        // Disables dependency metadata when building APKs.
        includeInApk = false
        // Disables dependency metadata when building Android App Bundles.
        includeInBundle = false
    }
}

androidComponents {
    // Run after Flutter's ABI-first onVariants callback. F-Droid needs every
    // APK of a release to sort ahead of every APK of the previous release.
    onVariants { variant ->
        val releaseVersionCode = Math.multiplyExact(flutter.versionCode, 1000)
        variant.outputs.forEach { output ->
            val abi = output.filters.find { it.filterType == FilterConfiguration.FilterType.ABI }?.identifier
            val abiCode =
                when (abi) {
                    null -> 0
                    "armeabi-v7a" -> 1
                    "arm64-v8a" -> 2
                    "x86_64" -> 4
                    else -> throw GradleException("Unsupported APK ABI: $abi")
                }
            output.versionCode.set(Math.addExact(releaseVersionCode, abiCode))
        }
    }

    onVariants(selector().withBuildType("release")) { variant ->
        // Direct APK downloads prioritize compressed size. Android extracts
        // these libraries at install time; retain identical library contents.
        val jniPackaging = variant.packaging.jniLibs
        jniPackaging.useLegacyPackaging.set(true)
        jniPackaging.useLegacyPackagingFromBundle.set(true)
    }
}

gradle.taskGraph.whenReady {
    // Fail-closed for release *builds*. Ignore incidental task names that
    // contain "Release" (for example ktlint's *ReleaseSourceSet* checks).
    val releaseRequested =
        allTasks.any { task ->
            val name = task.name
            name.contains("Release") && !name.contains("ktlint", ignoreCase = true)
        }
    if (releaseRequested) {
        val requiredVariables =
            listOf(
                "VOIDLINE_ANDROID_KEYSTORE",
                "VOIDLINE_ANDROID_STORE_PASSWORD",
                "VOIDLINE_ANDROID_KEY_ALIAS",
                "VOIDLINE_ANDROID_KEY_PASSWORD",
            )
        val missing = requiredVariables.filter { System.getenv(it).isNullOrBlank() }
        if (missing.isNotEmpty()) {
            throw GradleException(
                "Release signing is fail-closed; missing: ${missing.joinToString()}",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        allWarningsAsErrors.set(true)
    }
}

ktlint {
    version.set("1.8.0")
    android.set(true)
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.activity:activity:1.13.1")
    implementation("androidx.webkit:webkit:1.18.0")
    testImplementation("junit:junit:4.13.2")
    // Host-side Android unit tests otherwise resolve org.json to framework stubs.
    // Keep the real implementation test-only; Android still supplies it at runtime.
    testImplementation("org.json:json:20261213")
    // Flutter's Android plugin resolves this Kotlin metadata artifact late
    // while merging assets. Declare it explicitly so strict dependency
    // locking covers the same graph during both reports and real builds.
    runtimeOnly("org.jetbrains.kotlin:kotlin-stdlib-common:2.5.0")
}

dependencyLocking {
    lockAllConfigurations()
    // A single-ABI validation build intentionally does not resolve Flutter's
    // other engine artifacts. Keep normal/all-ABI CI strict, while permitting
    // unused locked ABI entries for an explicitly filtered local build.
    val filteredAbi = System.getenv("VOIDLINE_ANDROID_ABI")
    lockMode.set(
        if (filteredAbi.isNullOrBlank() || filteredAbi == "all") {
            org.gradle.api.artifacts.dsl.LockMode.STRICT
        } else {
            org.gradle.api.artifacts.dsl.LockMode.LENIENT
        },
    )
}

val rustBuildScript = rootProject.file("../../../tool/build_android_rust.ps1")
val rustAbiFilter = providers.environmentVariable("VOIDLINE_ANDROID_ABI").orElse("all")
val powerShellExecutable =
    if (System.getProperty("os.name").startsWith("Windows", ignoreCase = true)) {
        "powershell.exe"
    } else {
        "pwsh"
    }

fun registerRustAndroidBuild(
    name: String,
    profile: String,
) = tasks.register<Exec>(name) {
    group = "build"
    description = "Builds the Rust JNI library for every supported Android ABI."
    workingDir(rootProject.file("../../.."))
    commandLine(
        powerShellExecutable,
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        rustBuildScript.absolutePath,
        "-Profile",
        profile,
        "-AbiFilter",
        rustAbiFilter.get(),
    )
    inputs.files(
        rustBuildScript,
        rootProject.file("../../../Cargo.toml"),
        rootProject.file("../../../Cargo.lock"),
        rootProject.file("../../../rust-toolchain.toml"),
        rootProject.fileTree("../../../proto") {
            include("**/*.proto")
        },
        rootProject.fileTree("../../../crates") {
            include(
                "**/*.rs",
                "**/Cargo.toml",
                "**/CMakeLists.txt",
                "**/*.c",
                "**/*.cc",
                "**/*.cpp",
                "**/*.h",
                "**/*.hpp",
                "**/*.ipp",
            )
        },
        rootProject.fileTree("../../../third_party/boring-sys-4.22.0"),
        rootProject.fileTree("../../../third_party/ts_netstack_smoltcp-0.7.1"),
        rootProject.fileTree("../../../third_party/smoltcp-0.14.0"),
        rootProject.fileTree("../../../third_party/quiche-0.30.2"),
        rootProject.fileTree("../../../third_party/x25519-dalek-2.0.1"),
        // Gradle decides whether to invoke Cargo before build.rs can see these files.
        rootProject.fileTree("../../../third_party") {
            include("openvpn3-*/**", "mbedtls-*/**", "asio-*/**", "lz4-*/**", "xxhash-*/**")
        },
        rootProject.file("../../../tool/openvpn_sources.json"),
    )
    outputs.dir(file("src/main/jniLibs"))
    inputs.property("rustAbiFilter", rustAbiFilter)
}

val buildRustAndroidDebug = registerRustAndroidBuild("buildRustAndroidDebug", "debug")
val buildRustAndroidRelease = registerRustAndroidBuild("buildRustAndroidRelease", "release")

tasks.matching { it.name == "preDebugBuild" }.configureEach {
    dependsOn(buildRustAndroidDebug)
}
tasks.matching { it.name == "preProfileBuild" }.configureEach {
    dependsOn(buildRustAndroidRelease)
}
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(buildRustAndroidRelease)
}
