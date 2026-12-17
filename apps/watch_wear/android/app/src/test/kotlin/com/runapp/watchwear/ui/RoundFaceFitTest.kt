package com.runapp.watchwear.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Density
import androidx.test.core.app.ApplicationProvider
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.TimeSource
import com.github.takahirom.roborazzi.RobolectricDeviceQualifiers
import com.github.takahirom.roborazzi.captureRoboImage
import com.runapp.watchwear.CourseCueView
import com.runapp.watchwear.FinishedSummary
import com.runapp.watchwear.HeartRateAvailability
import com.runapp.watchwear.R
import com.runapp.watchwear.RaceRunState
import com.runapp.watchwear.RaceSummary
import com.runapp.watchwear.SyncFault
import com.runapp.watchwear.recording.DistanceUnit
import com.runapp.watchwear.recording.RouteMath
import com.runapp.watchwear.workout.PushedStep
import com.runapp.watchwear.workout.StepKind
import com.runapp.watchwear.workout.WorkoutView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import android.content.res.Configuration
import java.util.Locale
import kotlin.math.hypot

/// Play's round-screen check, as a test: the running, summary and pre-run
/// faces are laid out for real on a small (192 dp) and a large (227 dp) round
/// watch, at the default font size and at Wear's largest, and every stat line
/// and control has to sit inside the bezel without touching another.
///
/// The #1565 tests pinned the geometry (`RoundInsetsTest`); this one measures
/// what the screens actually draw, which is what the reviewer's watch shows.
/// Under `recordRoborazziDebug` each case is also written to
/// `build/outputs/roborazzi/fit/` to be looked at.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35])
class RoundFaceFitTest {
    @get:Rule
    val compose = createComposeRule()

    private var face by mutableStateOf<Face?>(null)

    private class Face(
        val name: String,
        val fontScale: Float,
        val locale: Locale? = null,
        val content: @Composable () -> Unit,
    )

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSSmallRound)
    fun `the running face fits a small round watch`() = checkAll("running-192", runningCases())

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `the running face fits a large round watch`() = checkAll("running-227", runningCases())

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSSmallRound)
    fun `the summary fits a small round watch`() = checkAll("summary-192", summaryCases())

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `the summary fits a large round watch`() = checkAll("summary-227", summaryCases())

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSSmallRound)
    fun `an armed discard fits a small round watch`() = armedDiscard("summary-192")

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `an armed discard fits a large round watch`() = armedDiscard("summary-227")

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSSmallRound)
    fun `the pre-run rows fit above Start on a small round watch`() = preRun("pre-run-192")

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `the pre-run rows fit above Start on a large round watch`() = preRun("pre-run-227")

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `the route ring shows only while a route is followed`() {
        show(Face("ring", 1f) { Running(routeRemainingM = 3_600.0, route = loop) })
        assertEquals(1, compose.onAllNodesWithTag(ROUTE_RING_TAG).fetchSemanticsNodes().size)
        show(Face("no-ring", 1f) { Running(routeRemainingM = null, route = emptyList()) })
        assertEquals(0, compose.onAllNodesWithTag(ROUTE_RING_TAG).fetchSemanticsNodes().size)
    }

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `off route shows only while the recorder holds the runner off it`() {
        show(Face("off-route-latched", 1f) {
            Running(routeRemainingM = 3_600.0, route = loop, offRouteDistanceM = 55.0, offRoute = true)
        })
        compose.onNodeWithText("Off route · 55 m").assertExists()
        // 30 m on the way back is still off route; 120 m is not until the recorder says so.
        show(Face("off-route-returning", 1f) {
            Running(routeRemainingM = 3_600.0, route = loop, offRouteDistanceM = 30.0, offRoute = true)
        })
        compose.onNodeWithText("Off route · 30 m").assertExists()
        show(Face("off-route-not-latched", 1f) {
            Running(routeRemainingM = 3_600.0, route = loop, offRouteDistanceM = 120.0, offRoute = false)
        })
        assertEquals(0, compose.onAllNodesWithText("Off route", substring = true).fetchSemanticsNodes().size)
    }

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `off route is in yards for a mile runner`() {
        show(Face("off-route-yards", 1f) {
            Running(
                routeRemainingM = 3_600.0,
                route = loop,
                unit = DistanceUnit.MI,
                offRouteDistanceM = 55.0,
                offRoute = true,
            )
        })
        compose.onNodeWithText("Off route · 60 yd").assertExists()
    }

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSSmallRound)
    fun `the always-on face says off route on a small round watch`() = ambientOffRoute("ambient-192")

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `the always-on face says off route on a large round watch`() = ambientOffRoute("ambient-227")

    private fun ambientOffRoute(prefix: String) {
        show(Face("$prefix-on-route", 1f) {
            Running(routeRemainingM = 3_600.0, route = loop, ambient = true, offRouteDistanceM = 120.0, offRoute = false)
        })
        assertEquals(0, compose.onAllNodesWithText("Off route", substring = true).fetchSemanticsNodes().size)
        for (tag in listOf("en") + LOCALES) {
            for (fontScale in FONT_SCALES) {
                for (unit in DistanceUnit.values()) {
                    val what = "$prefix-off-route-$tag-$unit-$fontScale"
                    val locale = Locale.forLanguageTag(tag)
                    show(Face(what, fontScale, locale) {
                        Running(
                            routeRemainingM = 3_600.0,
                            route = loop,
                            unit = unit,
                            ambient = true,
                            elapsedMs = (10 * 3600 + 32 * 60 + 14) * 1000L,
                            distanceM = 101_420.0,
                            offRouteDistanceM = 987.0,
                            offRoute = true,
                        )
                    })
                    val number = if (unit == DistanceUnit.MI) "1079" else "987"
                    val lines = compose.onAllNodesWithTag(AMBIENT_OFF_ROUTE_TAG).fetchSemanticsNodes()
                    assertEquals("$what: the off-route line is not on the always-on face", 1, lines.size)
                    compose.onNodeWithText(number, substring = true).assertExists()
                    val line = lines.single().boundsInRoot
                    assertInsideBezel("$what: the off-route line", line, inset = ROUND_SAFE_INSET.value * density)
                    assertTrue(
                        "$what: the off-route line is ${line.height / density} dp tall, too small to read at a glance",
                        line.height >= AMBIENT_LINE_MIN_DP * density,
                    )
                }
            }
        }
    }

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSSmallRound)
    fun `every language's button words fit their buttons on a small round watch`() = controlWords("words-192")

    @Test
    @Config(qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
    fun `every language's button words fit their buttons on a large round watch`() = controlWords("words-227")

    /// "Siguiente", "Concluído", "Arrêter": a word may be drawn smaller, but
    /// it has to be drawn whole, inside its own button.
    private fun controlWords(prefix: String) {
        val faces: List<Pair<String, @Composable () -> Unit>> = listOf(
            "running" to { Running(routeRemainingM = 3_600.0, route = loop) },
            "paused" to { Running(routeRemainingM = 3_600.0, route = loop, paused = true) },
            "unsynced" to { Summary(synced = false) },
            "synced" to { Summary(synced = true) },
        )
        for (tag in LOCALES) {
            for ((name, content) in faces) {
                for (fontScale in FONT_SCALES) {
                    val what = "$prefix-$tag-$name-$fontScale"
                    show(Face(what, fontScale, Locale.forLanguageTag(tag), content))
                    assertFaceFits(what, minStats = 4)
                    val controls = compose.onAllNodesWithTag(RUN_CONTROL_TAG).fetchSemanticsNodes().map { it.boundsInRoot }
                    val words = compose.onAllNodesWithTag(RUN_CONTROL_LABEL_TAG, useUnmergedTree = true)
                        .fetchSemanticsNodes().map { it.boundsInRoot }
                    assertTrue("$what: no button words found, this reads nothing", words.isNotEmpty())
                    for (word in words) {
                        val button = controls.firstOrNull { it.contains(word.center) }
                        assertTrue("$what: a word $word is in no button", button != null)
                        // Inside the button's circle at both ends of the word.
                        val r = button!!.width / 2f
                        val reach = hypot(word.width / 2f, word.height / 2f)
                        assertTrue(
                            "$what: a word ${word.width / density} dp wide passes its ${button.width / density} dp button",
                            reach <= r && hypot(word.center.x - button.center.x, word.center.y - button.center.y) <= 2f * density,
                        )
                    }
                }
            }
        }
    }

    private fun runningCases(): List<Pair<String, @Composable () -> Unit>> = listOf(
        "route" to { Running(routeRemainingM = 3_600.0, route = loop) },
        "free" to { Running(routeRemainingM = null, route = emptyList()) },
        "workout" to { Running(routeRemainingM = 3_600.0, route = loop, workoutView = repStep) },
        "paused" to { Running(routeRemainingM = 3_600.0, route = loop, paused = true) },
        // The widest elapsed time a run reaches, under both status banners.
        "long-no-gps" to {
            Running(
                routeRemainingM = 41_300.0,
                route = loop,
                elapsedMs = (10 * 3600 + 32 * 60 + 14) * 1000L,
                distanceM = 101_420.0,
                locationAvailable = false,
                offRouteDistanceM = 120.0,
                offRoute = true,
                bpm = null,
                hrAvailability = HeartRateAvailability.Unavailable,
            )
        },
        "miles" to { Running(routeRemainingM = 3_600.0, route = loop, unit = DistanceUnit.MI) },
        "off-route-miles" to {
            Running(
                routeRemainingM = 3_600.0,
                route = loop,
                unit = DistanceUnit.MI,
                offRouteDistanceM = 300.0,
                offRoute = true,
            )
        },
        // The states that stack the most lines over the time.
        "race-late" to {
            Running(
                routeRemainingM = 3_600.0,
                route = loop,
                raceRun = RaceRunState(gunStartDeviceMs = 0L, lateStart = true),
                raceToStartM = 140.0,
            )
        },
        "race-undo" to {
            Running(
                routeRemainingM = 3_600.0,
                route = loop,
                paused = true,
                raceRun = RaceRunState(gunStartDeviceMs = 0L, undoOpen = true),
            )
        },
        "course-refused" to {
            Running(routeRemainingM = 3_600.0, route = loop, courseCue = CourseCueView(finishedS = null, refused = true))
        },
    )

    private fun summaryCases(): List<Pair<String, @Composable () -> Unit>> = listOf(
        "synced" to { Summary(synced = true) },
        "unsynced" to { Summary(synced = false) },
        "fault" to { Summary(synced = false, syncFault = SyncFault.SignInRequired) },
        "signed-out" to { Summary(synced = false, authed = false) },
        "race" to { Summary(synced = false, race = RaceSummary(finished = true, durationS = 50 * 60 + 21)) },
    )

    private fun checkAll(prefix: String, cases: List<Pair<String, @Composable () -> Unit>>) {
        for ((name, content) in cases) {
            for (fontScale in FONT_SCALES) {
                show(Face("$prefix-$name-$fontScale", fontScale, content = content))
                assertFaceFits("$prefix $name at font scale $fontScale", minStats = 4)
            }
        }
    }

    private fun armedDiscard(prefix: String) {
        val discard = context.getString(R.string.cd_discard_unsaved_run)
        for (fontScale in FONT_SCALES) {
            show(Face("$prefix-armed-$fontScale", fontScale) { Summary(synced = false) })
            compose.onNodeWithContentDescription(discard).performClick()
            compose.waitForIdle()
            compose.onNodeWithContentDescription(context.getString(R.string.cd_discard_confirm)).assertExists()
            compose.onRoot().captureRoboImage("build/outputs/roborazzi/fit/$prefix-armed-$fontScale.png")
            assertFaceFits("$prefix armed discard at font scale $fontScale", minStats = 4)
        }
    }

    private fun preRun(prefix: String) {
        val start = context.getString(R.string.start)
        val rowLabels = listOf(R.string.activity, R.string.pace, R.string.route).map { context.getString(it) }

        show(Face("$prefix-1.0", 1f) { PreRun() })
        val startTop = compose.onNodeWithText(start).fetchSemanticsNode().parentBounds().top
        val rowHeights = rowLabels.map { label ->
            val row = compose.onNodeWithText(label).fetchSemanticsNode().parentBounds()
            assertTrue("$prefix: the $label row ends under Start", row.bottom <= startTop)
            // A row is a stadium: its end circles, not its box, meet the bezel.
            val r = screenPx / 2f
            val cap = row.height / 2f
            val reach = hypot(row.width / 2f - cap, row.center.y - r) + cap
            assertTrue("$prefix: the $label row passes the bezel", reach <= r + 0.5f)
            assertEquals("$prefix: the $label row is off centre", r, row.center.x, 1f)
            row.height
        }
        assertTrue(
            "$prefix: a setting row is under ${PRE_RUN_ROW_MIN_DP} dp tall",
            rowHeights.all { it >= PRE_RUN_ROW_MIN_DP * density - 0.5f },
        )
        assertTrue(
            "$prefix: Sign out shows at rest, so the list is cut by Start with a row half in view",
            compose.onAllNodesWithText(context.getString(R.string.sign_out)).fetchSemanticsNodes()
                .all { it.boundsInRoot.height <= 0f },
        )

        // Wear's largest font: the list may scroll, and what it draws still
        // stops at Start.
        show(Face("$prefix-$LARGEST_FONT_SCALE", LARGEST_FONT_SCALE) { PreRun() })
        val bigStartTop = compose.onNodeWithText(start).fetchSemanticsNode().parentBounds().top
        for (label in rowLabels) {
            val row = compose.onNodeWithText(label).fetchSemanticsNode().boundsInRoot
            assertTrue("$prefix large font: $label is drawn under Start", row.bottom <= bigStartTop + 0.5f)
        }
    }

    private fun SemanticsNode.parentBounds(): Rect {
        var node = this
        while (!node.config.contains(androidx.compose.ui.semantics.SemanticsActions.OnClick)) {
            node = node.parent ?: return boundsInRoot
        }
        return node.boundsInRoot
    }

    private fun show(next: Face) {
        if (!contentSet) {
            contentSet = true
            compose.setContent {
                val current = face
                Box(Modifier.fillMaxSize().background(DuskPalette.night)) {
                    if (current != null) {
                        val base = LocalDensity.current
                        val context = LocalContext.current
                        val localized = remember(current.locale) {
                            current.locale?.let { locale ->
                                val config = Configuration(context.resources.configuration)
                                config.setLocale(locale)
                                context.createConfigurationContext(config)
                            } ?: context
                        }
                        CompositionLocalProvider(
                            LocalDensity provides Density(base.density, current.fontScale),
                            LocalContext provides localized,
                            LocalResources provides localized.resources,
                            LocalConfiguration provides localized.resources.configuration,
                        ) {
                            DuskTheme { current.content() }
                        }
                    }
                }
            }
        }
        compose.runOnUiThread { face = null }
        compose.waitForIdle()
        compose.runOnUiThread { face = next }
        compose.waitForIdle()
        compose.onRoot().captureRoboImage("build/outputs/roborazzi/fit/${next.name}.png")
    }

    private var contentSet = false

    private val context get() = ApplicationProvider.getApplicationContext<android.content.Context>()
    private val density get() = context.resources.displayMetrics.density
    private val screenPx get() = context.resources.displayMetrics.widthPixels.toFloat()

    private fun assertFaceFits(what: String, minStats: Int) {
        val stats = compose.onAllNodesWithTag(RUN_STAT_TAG).fetchSemanticsNodes().map { it.boundsInRoot }
        val controls = compose.onAllNodesWithTag(RUN_CONTROL_TAG).fetchSemanticsNodes().map { it.boundsInRoot }
        assertTrue("$what: only ${stats.size} stat lines found, this reads nothing", stats.size >= minStats)
        assertTrue("$what: no controls found", controls.isNotEmpty())

        for (rect in stats) assertInsideBezel("$what: a stat line $rect", rect, inset = RING_CLEAR_DP * density)
        for (rect in controls) {
            assertTrue(
                "$what: a control is ${rect.width / density} x ${rect.height / density} dp, under $MIN_CONTROL_DP",
                rect.width >= MIN_CONTROL_DP * density - 0.5f && rect.height >= MIN_CONTROL_DP * density - 0.5f,
            )
            // A round button or a chip: its rounded ends, not its box, have
            // to clear the ring.
            val r = screenPx / 2f
            val cap = minOf(rect.width, rect.height) / 2f
            val reach = hypot(kotlin.math.abs(rect.center.x - r) + rect.width / 2f - cap, rect.center.y - r) + cap
            assertTrue("$what: a control $rect passes the bezel", reach <= r - RING_CLEAR_DP * density + 0.5f)
        }
        val all = stats + controls
        for (i in all.indices) for (j in i + 1 until all.size) {
            assertTrue(
                "$what: ${all[i]} overlaps ${all[j]}",
                !all[i].deflate(0.5f).overlaps(all[j].deflate(0.5f)),
            )
        }
    }

    private fun assertInsideBezel(what: String, rect: Rect, inset: Float) {
        val r = screenPx / 2f
        for ((x, y) in listOf(rect.left to rect.top, rect.right to rect.top, rect.left to rect.bottom, rect.right to rect.bottom)) {
            assertTrue("$what passes the bezel at ($x, $y)", hypot(x - r, y - r) <= r - inset + 0.5f)
        }
    }

    @Composable
    private fun Running(
        routeRemainingM: Double?,
        route: List<RouteMath.LatLng>,
        workoutView: WorkoutView? = null,
        paused: Boolean = false,
        elapsedMs: Long = (1 * 3600 + 32 * 60 + 14) * 1000L,
        distanceM: Double = 16_420.0,
        locationAvailable: Boolean = true,
        offRouteDistanceM: Double? = 4.0,
        offRoute: Boolean = false,
        ambient: Boolean = false,
        bpm: Int? = 152,
        hrAvailability: HeartRateAvailability = HeartRateAvailability.Available,
        unit: DistanceUnit = DistanceUnit.KM,
        raceRun: RaceRunState? = null,
        raceToStartM: Double? = null,
        courseCue: CourseCueView? = null,
    ) {
        RunningScreen(
            elapsedMs = elapsedMs,
            distanceM = distanceM,
            paceSecPerKm = 301.0,
            preferredUnit = unit,
            bpm = bpm,
            hrAvailability = hrAvailability,
            hrZoneCutoffs = listOf(114, 133, 152, 171, 190),
            lapCount = 16,
            paused = paused,
            locationAvailable = locationAvailable,
            noGpsYet = false,
            offRouteDistanceM = offRouteDistanceM,
            offRoute = offRoute,
            routeRemainingM = routeRemainingM,
            routeWaypoints = route,
            ambient = ambient,
            raceRun = raceRun,
            raceToStartM = raceToStartM,
            workoutView = workoutView,
            courseCue = courseCue,
            onPause = {},
            onResume = {},
            onLap = {},
            onStop = {},
            timeSource = FixedTime,
        )
    }

    @Composable
    private fun Summary(
        synced: Boolean,
        syncFault: SyncFault? = null,
        authed: Boolean = true,
        race: RaceSummary? = null,
    ) {
        PostRunScreen(
            summary = FinishedSummary(
                distanceM = 42_195.0,
                durationS = 3 * 3600 + 58 * 60 + 21,
                avgBpm = 148.0,
                lapCount = 42,
                activityType = "run",
                race = race,
                steps = 38_412,
            ),
            bodyWeightKg = null,
            showCalories = true,
            preferredUnit = DistanceUnit.KM,
            synced = synced,
            syncing = false,
            syncFault = syncFault,
            authed = authed,
            onSync = {},
            onSignIn = {},
            onStartNext = {},
            onDiscard = {},
            timeSource = FixedTime,
        )
    }

    @Composable
    private fun PreRun() {
        PreRunScreen(
            queuedCount = 0,
            queueUnreadable = false,
            rejectedCount = 0,
            syncBlockedBy = null,
            syncing = false,
            authed = true,
            authFault = null,
            online = true,
            batteryOptimised = false,
            batteryPercent = 86,
            activeRace = null,
            onToggleAttempt = {},
            pendingRecoveryDistance = null,
            preferredUnit = DistanceUnit.KM,
            activityType = "run",
            selectedRouteName = "Riverside loop",
            selectedRouteWaypoints = loop,
            targetPaceSecPerKm = 300,
            todaysWorkout = null,
            followWorkout = false,
            onToggleWorkout = {},
            onCycleActivity = {},
            onCyclePace = {},
            onOpenRoutePicker = {},
            onStart = {},
            onSignIn = {},
            onSignOut = {},
            onFixBattery = {},
            onRecover = {},
            onDiscardRecovery = {},
            onSync = {},
            onDiscardRejected = {},
            onOpenCalibration = null,
            listState = rememberScalingLazyListState(initialCenterItemIndex = 0),
        )
    }

    private object FixedTime : TimeSource {
        override val currentTime: String
            @Composable get() = "12:30"
    }

    private val loop: List<RouteMath.LatLng> = (0..60).map { i ->
        val t = 2 * Math.PI * i / 60
        RouteMath.LatLng(45.0 + 0.0105 * Math.sin(t), 7.0 + 0.0150 * Math.cos(t))
    }

    private val repStep = WorkoutView(
        step = PushedStep(
            kind = StepKind.Rep,
            repIndex = 3,
            repTotal = 6,
            distanceM = 800,
            durationS = null,
            paceSPerKm = 270,
            toleranceSPerKm = 10,
        ),
        index = 4,
        stepCount = 13,
        remainingM = 340.0,
        remainingS = null,
        paced = true,
    )

    private companion object {
        /// Wear's font-size setting runs from 0.94 to 1.24.
        const val LARGEST_FONT_SCALE = 1.24f
        /// A caption line on this theme is about 16 dp tall at the default font.
        const val AMBIENT_LINE_MIN_DP = 11f
        val FONT_SCALES = listOf(1f, LARGEST_FONT_SCALE)

        /// The six shipped translations; English is every other case here.
        val LOCALES = listOf("de", "es", "fr", "ja", "pt-BR", "pt-PT")

        /// The route-progress ring's outer 5 dp: nothing may be drawn on it.
        const val RING_CLEAR_DP = 5f
    }
}
