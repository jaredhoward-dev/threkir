package com.runapp.watchwear.ui.store

import android.graphics.Rect
import android.widget.FrameLayout
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeSource
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.renderer.TileRenderer
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.rendering.ComplicationDrawable
import com.github.takahirom.roborazzi.RobolectricDeviceQualifiers
import com.github.takahirom.roborazzi.captureRoboImage
import com.google.common.util.concurrent.ListenableFuture
import com.runapp.watchwear.FinishedSummary
import com.runapp.watchwear.HeartRateAvailability
import com.runapp.watchwear.complications.ActiveRunComplicationService
import com.runapp.watchwear.recording.DistanceUnit
import com.runapp.watchwear.recording.RecordingRepository
import com.runapp.watchwear.recording.RouteMath
import com.runapp.watchwear.tiles.ActiveRunTileService
import com.runapp.watchwear.ui.DuskPalette
import com.runapp.watchwear.ui.DuskTheme
import com.runapp.watchwear.ui.PostRunScreen
import com.runapp.watchwear.ui.PreRunScreen
import com.runapp.watchwear.ui.RunningScreen
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.time.Instant
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/// The Wear OS store screenshots, rendered on the JVM with seeded demo data
/// and no account. `assets/store/wear/gen-wear-screenshots.sh` records them
/// and flattens each onto an opaque square for Play; a plain
/// `testDebugUnitTest` renders every one and writes nothing.
///
/// Five, in Play's listing order, each a different surface: the running
/// screen, the start screen, the tile, the complication, the summary. The
/// first two and the last are the app's Compose screens, and tell one run:
/// the route picked on the start screen is the one the running screen is
/// 6.42 km into with 3.60 km to go, and the summary is that 10.02 km done.
/// The tile is the layout `ActiveRunTileService`
/// answers a tile request with, inflated by the AndroidX tile renderer. The
/// complication is the data `ActiveRunComplicationService` gives a watch
/// face, drawn by the AndroidX complication renderer on a plain digital
/// face: the watch face itself is not this app's, so it is kept to a clock
/// and a date and imitates no vendor's.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = RobolectricDeviceQualifiers.WearOSLargeRound)
class WearStoreScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @After
    fun resetRecording() = RecordingRepository.reset()

    @Test
    fun running() = capture("01-running") {
        Running()
    }

    @Test
    fun start() = capture("02-start") {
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
            selectedRouteName = "River loop",
            selectedRouteWaypoints = DemoRoute.loop,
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

    @Test
    fun tile() {
        RecordingRepository.update {
            it.copy(
                stage = RecordingRepository.Stage.Recording,
                elapsedMs = ELAPSED_MS,
                distanceM = DISTANCE_M,
                paceSecPerKm = PACE_SEC_PER_KM,
                preferredUnit = DistanceUnit.KM,
            )
        }
        val service = Robolectric.buildService(ActiveRunTileService::class.java).create().get()
        // `onTileRequest` is the platform's entry point, protected on the
        // service: reached here the way the Tiles host reaches it.
        val onTileRequest = ActiveRunTileService::class.java
            .getDeclaredMethod("onTileRequest", RequestBuilders.TileRequest::class.java)
            .apply { isAccessible = true }
        @Suppress("UNCHECKED_CAST")
        val tile = (onTileRequest.invoke(service, RequestBuilders.TileRequest.Builder().build())
            as ListenableFuture<TileBuilders.Tile>).get()
        val layout = checkNotNull(tile.tileTimeline?.timelineEntries?.firstOrNull()?.layout) {
            "the active-run tile has no layout"
        }
        val resources = ResourceBuilders.Resources.Builder().setVersion(tile.resourcesVersion).build()
        capture("03-tile") {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { context ->
                    FrameLayout(context).also { parent ->
                        TileRenderer(context, ContextCompat.getMainExecutor(context)) {}
                            .inflateAsync(layout, resources, parent)
                    }
                },
            )
        }
    }

    @Test
    fun complication() {
        val service = Robolectric.buildService(ActiveRunComplicationService::class.java).create().get()
        val data = checkNotNull(service.getPreviewData(ComplicationType.LONG_TEXT)) {
            "the run complication offers no long-text data"
        }
        capture("04-complication") { WatchFace(data) }
    }

    @Test
    fun summary() = capture("05-summary") {
        PostRunScreen(
            summary = FinishedSummary(
                distanceM = 10_020.0,
                durationS = 50 * 60 + 21,
                avgBpm = 148.0,
                lapCount = 10,
                activityType = "run",
                steps = 9_640,
            ),
            bodyWeightKg = 68.0,
            showCalories = true,
            preferredUnit = DistanceUnit.KM,
            synced = true,
            syncing = false,
            syncFault = null,
            authed = true,
            onSync = {},
            onSignIn = {},
            onStartNext = {},
            onDiscard = {},
            timeSource = FixedTime,
        )
    }

    @Composable
    private fun Running() {
        RunningScreen(
            elapsedMs = ELAPSED_MS,
            distanceM = DISTANCE_M,
            paceSecPerKm = PACE_SEC_PER_KM,
            preferredUnit = DistanceUnit.KM,
            bpm = 152,
            hrAvailability = HeartRateAvailability.Available,
            hrZoneCutoffs = listOf(114, 133, 152, 171, 190),
            lapCount = 0,
            paused = false,
            locationAvailable = true,
            noGpsYet = false,
            offRouteDistanceM = 4.0,
            offRoute = false,
            routeRemainingM = 3_600.0,
            routeWaypoints = DemoRoute.loop,
            ambient = false,
            raceRun = null,
            raceToStartM = null,
            workoutView = null,
            courseCue = null,
            onPause = {},
            onResume = {},
            onLap = {},
            onStop = {},
            timeSource = FixedTime,
        )
    }

    /// A plain digital watch face holding the run complication in one
    /// long-text slot, drawn by the renderer watch faces use.
    @Composable
    private fun WatchFace(data: ComplicationData) {
        val context = LocalContext.current
        val drawable = ComplicationDrawable(context).apply {
            activeStyle.backgroundColor = DuskPalette.nightRaised.toArgb()
            activeStyle.borderColor = Color.Transparent.toArgb()
            activeStyle.textColor = DuskPalette.mist.toArgb()
            activeStyle.titleColor = DuskPalette.mistMuted.toArgb()
            activeStyle.iconColor = DuskPalette.coral.toArgb()
            currentTime = Instant.EPOCH
            setComplicationData(data, false)
        }
        Column(
            modifier = Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Text("TUE 8", style = MaterialTheme.typography.caption1, color = DuskPalette.mistMuted)
            Text(
                FixedTime.currentTime,
                style = MaterialTheme.typography.display1.copy(fontSize = 64.sp),
                color = DuskPalette.mist,
            )
            Spacer(Modifier.height(10.dp))
            Canvas(Modifier.size(width = 164.dp, height = 48.dp)) {
                drawable.bounds = Rect(0, 0, size.width.toInt(), size.height.toInt())
                drawable.setBorderRadiusActive(size.height.toInt() / 2)
                drawable.draw(drawContext.canvas.nativeCanvas)
            }
        }
    }

    private fun ComplicationDrawable.setBorderRadiusActive(radiusPx: Int) {
        activeStyle.borderRadius = radiusPx
    }

    /// The screen on the night background the app's window has, with the
    /// clock pinned so a re-run reproduces the same pixels.
    private fun capture(name: String, screen: @Composable () -> Unit) {
        compose.setContent {
            DuskTheme {
                Box(Modifier.fillMaxSize().background(Color.Black)) {
                    screen()
                }
            }
        }
        compose.waitForIdle()
        compose.onRoot().captureRoboImage("build/outputs/roborazzi/store/$name.png")
    }

    private object FixedTime : TimeSource {
        override val currentTime: String
            @Composable get() = "7:30"
    }

    private companion object {
        const val ELAPSED_MS = (32 * 60 + 14) * 1000L
        const val DISTANCE_M = 6_420.0
        const val PACE_SEC_PER_KM = 301.0
    }
}

/// A made-up 10 km loop: a rounded lobe shape, not any real place, so the
/// screenshots carry no one's location.
private object DemoRoute {
    val loop: List<RouteMath.LatLng> = (0..240).map { i ->
        val t = 2 * PI * i / 240
        val r = 1.0 + 0.28 * sin(3 * t) + 0.12 * cos(5 * t)
        RouteMath.LatLng(45.0 + 0.0105 * r * sin(t), 7.0 + 0.0150 * r * cos(t))
    }
}
