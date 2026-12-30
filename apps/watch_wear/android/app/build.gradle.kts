import java.io.File
import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    // `org.jetbrains.kotlin.android` is built-in from AGP 9.0.
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
    id("io.github.takahirom.roborazzi")
}

// Gradle-time env reader (repo-wide convention, decisions §137): load the
// committed, non-secret `.env.development` defaults, then overlay a gitignored
// `.env.local` if present so a per-machine override wins. Missing files → every
// flag defaults to the safe production value. DEV-only; the release build type
// reads nothing from these (see the defaultConfig note below).
val envProps = Properties().apply {
    rootProject.file(".env.development").takeIf { it.exists() }
        ?.inputStream()?.use { load(it) }
    rootProject.file(".env.local").takeIf { it.exists() }
        ?.inputStream()?.use { load(it) }
}
// The accepted-affirmative set is the repo's, not this file's: `1`, `true`,
// `yes`, `on`, trimmed and case-insensitive. It used to be `== "true"` alone,
// which is the decisions.md § 709 defect on a fourth rail — and the two flags
// it carries are NEGATIVE, so the narrow parse failed OPEN. `DISABLE_HR=1`
// left the emulator's synthetic heart-rate samples streaming into the runs
// table, which is the exact thing the flag exists to stop. Canonical rails:
// `apps/web/src/lib/core/env_flag.ts` + `apps/mobile_android/lib/env_flag.dart`;
// `EnvFlagParityTest` reads the web one and fails when this drifts from it.
fun envFlag(key: String): Boolean {
    val raw = envProps.getProperty(key) ?: project.findProperty(key) as? String
    val v = (raw ?: "").trim().lowercase()
    return v == "1" || v == "true" || v == "yes" || v == "on"
}
// A key present but empty falls back to `default` rather than to "" — an
// operator who writes `APP_RELEASE=` has supplied no release name, and the
// difference is visible: Sentry tags anything that is not "dev" as the
// production environment.
fun envString(key: String, default: String = ""): String {
    val raw = envProps.getProperty(key) ?: project.findProperty(key) as? String
    return raw?.trim()?.takeIf { it.isNotEmpty() } ?: default
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

android {
    namespace = "com.runapp.watchwear"
    // androidx.lifecycle:*-compose 2.11.0 requires compileSdk 37 (AGP 9.2.1
    // + Gradle 9.6 support it); Compose 1.13 (BOM 2026.11.01) requires the
    // 37.1 minor API level. targetSdk stays 35: at 36 heart rate needs
    // READ_HEART_RATE wired, and ManifestPermissionCoverageTest fails until it
    // is (decisions § 2546).
    compileSdk {
        version = release(37) {
            minorApiLevel = 1
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // The PHONE app's package. Wear OS ships as a form factor of its Play
        // listing, and the Wearable Data Layer the session, route and workout
        // bridges ride on only connects installs whose package name and
        // signature match across the two devices (decisions § 2529).
        applicationId = "com.threkir.app"
        // API 30 = Wear OS 3. `androidx.health:health-services-client` requires 30+
        // regardless, so we set it here rather than as a library override.
        minSdk = 30
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"

        // RELEASE-SAFE BASELINE. `defaultConfig` reads NOTHING from the
        // committed `apps/watch_wear/android/.env.development` (envProps) —
        // every value here comes from a `-P` gradle flag or is a hardcoded
        // safe-for-release default — so a release artifact can never inherit a
        // local-dev value. The committed `.env.development` is applied ONLY by
        // the `debug { }` build type below, which re-reads these via envString
        // / envFlag and overrides the baseline for local dev.
        //
        // SUPABASE_URL / SUPABASE_ANON_KEY come from `-PSUPABASE_URL=...
        // -PSUPABASE_ANON_KEY=...` (the release workflow injects production
        // values from `secrets.SUPABASE_*`). No default URL or key is
        // hardcoded — a misconfigured release fails the OkHttp request loudly
        // rather than silently baking a dev default into the artifact (audit).
        val supabaseUrl: String = (project.findProperty("SUPABASE_URL") as String?)
            ?: ""
        val supabaseAnonKey: String = (project.findProperty("SUPABASE_ANON_KEY") as String?)
            ?: ""
        buildConfigField("String", "SUPABASE_URL", "\"$supabaseUrl\"")
        buildConfigField("String", "SUPABASE_ANON_KEY", "\"$supabaseAnonKey\"")

        // Dev toggles — pinned to their safe-for-release defaults here (NOT
        // read from `.env.local`, or the committed file would leak into
        // release). BYPASS_LOGIN off (no seed-creds in a shipping build); HR +
        // TTS on (real watches record optical HR / speak cues); no tile
        // override (release uses the MapTiler `-P` key). The `debug { }` block
        // re-reads all of these from `.env.local`.
        buildConfigField("boolean", "BYPASS_LOGIN", "false")
        buildConfigField("boolean", "ENABLE_HR", "true")
        buildConfigField("boolean", "ENABLE_TTS", "true")
        // MapTiler key + Sentry come from `-P` flags in release (empty ⇒ the
        // feature is a no-op); the tile-URL override is debug-only so it is
        // pinned empty here.
        buildConfigField(
            "String", "PUBLIC_MAPTILER_KEY",
            "\"${(project.findProperty("PUBLIC_MAPTILER_KEY") as String?) ?: ""}\"",
        )
        buildConfigField("String", "PUBLIC_TILE_URL_TEMPLATE", "\"\"")
        buildConfigField(
            "String", "SENTRY_DSN",
            "\"${(project.findProperty("SENTRY_DSN") as String?) ?: ""}\"",
        )
        buildConfigField(
            "String", "APP_RELEASE",
            "\"${(project.findProperty("APP_RELEASE") as String?) ?: "dev"}\"",
        )
        // Play Integrity's Cloud project number for run attestation
        // (decisions § 2670, § 2682): the number the phone builds in with
        // `--dart-define=PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER`, passed here as
        // `-PPLAY_INTEGRITY_CLOUD_PROJECT_NUMBER`. Not a secret. Empty (every
        // build today), the watch never asks Google for a token. Set here
        // only, so debug and release read the same flag.
        buildConfigField(
            "String", "PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER",
            "\"${((project.findProperty("PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER") as String?) ?: "").filter { it.isDigit() }}\"",
        )
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    // Robolectric reads the merged resources (strings, the launcher mark) for
    // the store screenshot tests in `src/test/.../store/`.
    testOptions {
        unitTests.isIncludeAndroidResources = true
    }

    // Release signing config. Matches the pattern used by
    // `apps/mobile_android`: if `key.properties` exists at the Android
    // project root, use it; otherwise fall back to the debug key so
    // local `./gradlew assembleRelease` on a clean checkout still
    // produces an installable (though untrusted) APK. CI supplies the
    // real keystore via secrets.
    val keystoreFile = rootProject.file("key.properties")
    val keystoreProps = Properties().apply {
        if (keystoreFile.exists()) keystoreFile.inputStream().use { load(it) }
    }

    signingConfigs {
        if (keystoreFile.exists()) {
            create("release") {
                keyAlias = keystoreProps["keyAlias"] as String
                keyPassword = keystoreProps["keyPassword"] as String
                storeFile = file(keystoreProps["storeFile"] as String)
                storePassword = keystoreProps["storePassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            // Local-stack dev defaults from the committed
            // `apps/watch_wear/android/.env.local`. These OVERRIDE the
            // safe-for-release `defaultConfig` baseline above and are confined
            // to the debug build type, so they can never reach a release
            // artifact. A fresh clone gets a working local-stack build with no
            // `-P` flags: SUPABASE_URL/ANON point at the loopback stack,
            // BYPASS_LOGIN auto-signs-in the seed user, and the tile override
            // uses the local Protomaps server.
            buildConfigField("String", "SUPABASE_URL", "\"${envString("SUPABASE_URL")}\"")
            buildConfigField("String", "SUPABASE_ANON_KEY", "\"${envString("SUPABASE_ANON_KEY")}\"")
            buildConfigField("boolean", "BYPASS_LOGIN", envFlag("BYPASS_LOGIN").toString())
            buildConfigField("boolean", "ENABLE_HR", (!envFlag("DISABLE_HR")).toString())
            buildConfigField("boolean", "ENABLE_TTS", (!envFlag("DISABLE_TTS")).toString())
            buildConfigField(
                "String", "PUBLIC_MAPTILER_KEY",
                "\"${envString("PUBLIC_MAPTILER_KEY")}\"",
            )
            buildConfigField(
                "String", "PUBLIC_TILE_URL_TEMPLATE",
                "\"${envString("PUBLIC_TILE_URL_TEMPLATE")}\"",
            )
            buildConfigField("String", "SENTRY_DSN", "\"${envString("SENTRY_DSN")}\"")
            buildConfigField(
                "String", "APP_RELEASE",
                "\"${envString("APP_RELEASE", "dev")}\"",
            )
        }
        release {
            // R8 and resource shrinking: Play Console flags a bundle whose DEX
            // optimisation is under 25% (decisions § 3602). Every library here
            // ships its own keep rules and the app reflects on none of its own
            // classes, so there is no proguard-rules.pro. Debug is not shrunk,
            // so a missing rule breaks the release build alone: run that one
            // after adding a library or a reflective call.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // Packs the symbol table of any unstripped native library into the
            // AAB's BUNDLE-METADATA, which Play reads on upload. Every library
            // the watch ships today (Sentry, DataStore, androidx.graphics) comes
            // prebuilt and already stripped, so there is nothing to extract and
            // Play's "debug symbols" warning on this bundle is expected
            // (docs/ops/releasing.md § Play's symbol warnings).
            ndk { debugSymbolLevel = "SYMBOL_TABLE" }
            signingConfig = if (keystoreFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// Several unit tests are source-level guards over files the compiler never
// sees: the locale string sets under `src/main/res` and these build scripts
// (LocaleReachTest, L10nResourceParityTest, ActivityTypeVocabularyTest).
// Neither is an input to the test task by default, so adding an undeclared
// `values-xx/strings.xml` leaves `testDebugUnitTest` UP-TO-DATE and reports
// green on exactly the change the guards exist to catch.
//
// Six more of those files live OUTSIDE this Gradle build entirely, reached via
// `WearLocales.findUp`, and the same hole was open on all of them. Measured,
// not inferred: renaming `anon_key` to `anonKey` in the phone's
// `WearAuthBridge.kt` — the /supabase_session drift `DataLayerContractTest`
// exists to catch, whose consequence is a wrist that is never signed in —
// left `testDebugUnitTest` UP-TO-DATE and the build SUCCESSFUL. CI escapes it
// only because it checks out clean each run, so nothing there is ever
// up to date; a local `./gradlew testDebugUnitTest` reported green.
//
// A missing file in an input collection is not an error, so a checkout without
// the sibling trees still builds — and the guards themselves already assert
// they located what they read, so a tree that is genuinely absent fails loudly
// in the test rather than quietly here.
val repoRoot: File? = generateSequence(rootProject.projectDir) { it.parentFile }
    .firstOrNull { File(it, "apps/watch_wear/android/app/build.gradle.kts").isFile }

tasks.withType<Test>().configureEach {
    inputs.dir("src/main/res")
        .withPathSensitivity(PathSensitivity.RELATIVE)
        .withPropertyName("guardedResourceSet")
    // The main source read AS TEXT. `SilentFailureGuardTest` walks every `.kt`
    // under here and `ViewModelStreamResilienceTest` reads one of them, and
    // neither reads a class: a unit test's classpath carries the compiled
    // output, so what makes a source change re-run this task is bytecode
    // moving. A COMMENT does not move it — and a comment is precisely what
    // both guards accept as a swallow's stated reason, so deleting the reason
    // beside a `runCatching` that drops its Result would leave this task
    // UP-TO-DATE on the exact edit the rule exists to refuse. Same shape as
    // the resource set above and the cross-tree files below.
    inputs.dir("src/main/kotlin")
        .withPathSensitivity(PathSensitivity.RELATIVE)
        .withPropertyName("guardedMainSources")
    // ManifestGuardsTest + ManifestPermissionCoverageTest read this directly.
    // It is not on a unit test's classpath, so nothing else makes it an input.
    inputs.file("src/main/AndroidManifest.xml")
        .withPathSensitivity(PathSensitivity.NAME_ONLY)
        .withPropertyName("guardedManifest")
    inputs.files(
        project.file("build.gradle.kts"),
        rootProject.file("build.gradle.kts"),
        rootProject.file("settings.gradle.kts"),
    )
        .withPathSensitivity(PathSensitivity.RELATIVE)
        .withPropertyName("guardedBuildScripts")
    repoRoot?.let { root ->
        inputs.files(
            // DataLayerContractTest: both halves of the two Wearable Data
            // Layer contracts.
            root.resolve("apps/mobile_android/android/app/src/main/kotlin/com/threkir/app/WearAuthBridge.kt"),
            root.resolve("apps/mobile_android/android/app/src/main/kotlin/com/threkir/app/WearRoutesBridge.kt"),
            root.resolve("apps/mobile_android/android/app/src/main/kotlin/com/threkir/app/WearWorkoutBridge.kt"),
            root.resolve("apps/mobile_android/android/app/src/main/kotlin/com/threkir/app/WearParkCoursesBridge.kt"),
            // WorkoutPushFixtureTest + WorkoutRunnerTest: the payload and the
            // step-runner vectors the phone and watchOS are held to, and the
            // phone writer's payload version.
            root.resolve("fixtures/watch_workout_payload.json"),
            root.resolve("apps/mobile_android/lib/watch_workout_push.dart"),
            // EnvFlagParityTest: the canonical accepted-affirmative set.
            root.resolve("apps/web/src/lib/core/env_flag.ts"),
            // MetadataRegistryTest: the runs.metadata key registry.
            root.resolve("docs/backend/metadata.md"),
            // GpsDistanceEstimatorTest: the cross-port golden vectors.
            root.resolve("fixtures/gps_distance_vectors.json"),
            // RaceFinishTest: the race_finish case table the phone reads too.
            root.resolve("fixtures/race_finish_cases.json"),
            // GateCrossingTest: the gate_crossing case table web and the
            // phone read too.
            root.resolve("fixtures/gate_crossing_cases.json"),
            // LiveCourseTimerTest, CourseGatesTest, ParkCourseBridgeTest: the
            // matcher's park course runs, the course_gates case table and the
            // /park_courses payload contract.
            root.resolve("fixtures/park_course_runs.json"),
            root.resolve("fixtures/course_gates_cases.json"),
            root.resolve("fixtures/wear_park_courses_payload.json"),
            // EffortPhysicsTest: the physics check's case table web and the
            // phone read too.
            root.resolve("fixtures/segment_effort_physics_cases.json"),
            // RunAttestationTest: the server's request-hash prefix and the
            // phone's Play Integrity pin.
            root.resolve("apps/backend/supabase/functions/run-attest/lib.ts"),
            root.resolve("apps/mobile_android/android/app/build.gradle.kts"),
        )
            .withPathSensitivity(PathSensitivity.NAME_ONLY)
            .withPropertyName("guardedCrossTreeFiles")
        // ActivityTypeVocabularyTest: the activity_type CHECK and the two
        // client label catalogues it is held against. LiveCourseTimerTest
        // holds the course refusal to the phone's ARB sentence.
        inputs.files(
            fileTree(root.resolve("apps/backend/supabase/migrations")),
            fileTree(root.resolve("apps/web/src/lib/i18n/locales")),
            fileTree(root.resolve("apps/mobile_android/lib/l10n")),
        )
            .withPathSensitivity(PathSensitivity.RELATIVE)
            .withPropertyName("guardedCrossTreeSets")
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")


    // Compose
    val composeBom = platform("androidx.compose:compose-bom:2026.12.00")
    implementation(composeBom)

    // Store screenshots (`WearStoreScreenshotTest`, assets/store/wear/).
    // `./gradlew recordRoborazziDebug` writes them; a plain test run renders
    // every screen and writes nothing, so CI keeps the generator compiling and
    // rendering without committing to pixel comparisons.
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation("io.github.takahirom.roborazzi:roborazzi:1.82.0")
    testImplementation("io.github.takahirom.roborazzi:roborazzi-compose:1.82.0")
    testImplementation(composeBom)
    testImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")

    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.11.0")
    implementation("androidx.compose.material:material-icons-core")

    // Compose-for-Wear
    implementation("androidx.wear.compose:compose-material:1.7.0")
    implementation("androidx.wear.compose:compose-foundation:1.7.0")
    implementation("androidx.wear.compose:compose-navigation:1.7.0")
    implementation("androidx.wear:wear-ongoing:1.1.1")
    // AmbientLifecycleObserver + AmbientAware lives here.
    implementation("androidx.wear:wear:1.4.0")

    // Tiles + ProtoLayout for the active-run tile. ProtoLayout is the
    // modern layout dialect (replaces the older `wear-tiles-material`
    // builders); the `tooling-preview` artefact is the side-loadable
    // tile preview Studio uses, kept off the release classpath via
    // `debugImplementation`.
    implementation("androidx.wear.tiles:tiles:1.6.2")
    implementation("androidx.wear.protolayout:protolayout:1.4.2")
    implementation("androidx.wear.protolayout:protolayout-material:1.4.2")
    implementation("androidx.wear.protolayout:protolayout-expression:1.4.2")
    debugImplementation("androidx.wear.tiles:tiles-renderer:1.6.2")
    // Draws the run complication the way a watch face does, for its store
    // screenshot (`WearStoreScreenshotTest`). Debug, not test: it is an AAR
    // whose resources have to be merged, and this keeps it off the release
    // classpath like the tile renderer above. 1.2.1 is the renderer's latest
    // stable release (Google Maven, checked 2026-12-07); it has no 1.3.0
    // beside the data source's.
    debugImplementation("androidx.wear.watchface:watchface-complications-rendering:1.2.1")

    // Watch-face complication data source (the active-run / last-run
    // complication). The `-data` artefact with the ComplicationData builders
    // comes in through this one's api scope; the `-ktx` suspending wrapper is
    // not used, the service runs its own scope.
    implementation("androidx.wear.watchface:watchface-complications-data-source:1.3.0")

    // Health Services (live HR). 1.1.0-rc01 is the latest pre-stable; 1.0.0
    // is the last stable tag but lacks the flow helpers we want. Move to
    // 1.1.0 stable when it ships.
    implementation("androidx.health:health-services-client:1.1.0")
    implementation("androidx.concurrent:concurrent-futures-ktx:1.3.0")
    implementation("com.google.guava:guava:33.8.0-android")

    // Location
    implementation("com.google.android.gms:play-services-location:21.4.0")

    // Play Integrity Standard API, for run attestation (decisions § 2670,
    // § 2682). The phone's version (apps/mobile_android/android/app/
    // build.gradle.kts); move the two together. Only called while the
    // server gate is on and a Cloud project number is built in.
    implementation("com.google.android.play:integrity:1.7.0")

    // Wearable Data Layer — receives Supabase session handoff from the paired phone.
    implementation("com.google.android.gms:play-services-wearable:20.0.1")

    // Networking
    implementation("com.squareup.okhttp3:okhttp:5.5.1")

    // Local persistence
    implementation("androidx.datastore:datastore-preferences:1.3.0")

    // Encrypted storage for the auth session (access + refresh tokens are
    // bearer credentials — they live in EncryptedSharedPreferences, not
    // plaintext DataStore). 1.1.0-alpha06 is the build the MasterKey.Builder
    // API ships in; security-crypto has no newer stable than 1.0.0.
    implementation("androidx.security:security-crypto:1.1.0")

    // Serialization + coroutines
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.11.0")

    // Sentry crash reporting. Init in WatchWearApplication.onCreate (the
    // SDK's manifest auto-init is off); gated on a non-blank
    // BuildConfig.SENTRY_DSN so a build without one is a no-op. The Android SDK auto-captures unhandled JVM exceptions;
    // we additionally wire breadcrumbs in long-running paths via
    // Sentry.captureException calls from coroutine catch blocks.
    implementation("io.sentry:sentry-android:8.69.1")
}
