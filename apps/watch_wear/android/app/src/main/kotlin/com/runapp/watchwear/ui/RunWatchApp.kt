package com.runapp.watchwear.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.automirrored.filled.ExitToApp
import androidx.compose.material.icons.filled.Warning
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.compose.foundation.lazy.AutoCenteringParams
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.ScalingLazyColumnDefaults
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.foundation.rotary.RotaryScrollableDefaults
import androidx.wear.compose.foundation.rotary.rotaryScrollable
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import androidx.wear.compose.material.Button
import androidx.wear.compose.material.ButtonDefaults
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.CircularProgressIndicator
import androidx.wear.compose.material.CompactChip
import androidx.wear.compose.material.Icon
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.PositionIndicator
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeSource
import androidx.wear.compose.material.TimeText
import androidx.wear.compose.material.TimeTextDefaults
import androidx.wear.compose.material.Vignette
import androidx.wear.compose.material.VignettePosition
import com.runapp.watchwear.BuildConfig
import com.runapp.watchwear.LineCalibrationCapture
import com.runapp.watchwear.R
import com.runapp.watchwear.RunViewModel
import com.runapp.watchwear.Stage
import com.runapp.watchwear.hrZoneOf
import com.runapp.watchwear.system.BatteryOptimization
import android.app.Activity
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import androidx.compose.animation.AnimatedVisibility
import com.runapp.watchwear.HeartRateAvailability
import com.runapp.watchwear.HeartRateCaptionKind
import com.runapp.watchwear.heartRateCaption
import com.runapp.watchwear.PermissionCost
import com.runapp.watchwear.PermissionOutcome
import com.runapp.watchwear.permissionOutcome
import com.runapp.watchwear.shouldInterruptForCosts
import com.runapp.watchwear.system.AppSettings
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Shadow

@Composable
fun RunWatchApp(vm: RunViewModel, activity: Activity, isAmbient: Boolean = false) {
    val state by vm.state.collectAsStateWithLifecycle()
    // Brief 3-2-1 overlay between permission grant and the ViewModel's
    // `start()` call. UI-only — the recording service isn't live during
    // the countdown. Mirrors the user-visible behaviour on Android.
    var showCountdown by remember { mutableStateOf(false) }
    // Non-null while the notice is up. A denial used to set nothing at
    // all, so tapping GO and declining returned the runner to an
    // unchanged pre-run screen — a dead button on a device with no
    // keyboard to ask questions with.
    var permissionNotice by remember { mutableStateOf<PermissionOutcome?>(null) }
    var degradedNoticeShown by rememberSaveable { mutableStateOf(false) }
    val requestedPermissions = remember {
        buildList {
            add(Manifest.permission.ACCESS_FINE_LOCATION)
            // From Android 12 a FINE request without COARSE is ignored
            // outright and no dialog appears. Asking for both
            // is also what makes the dialog re-offer Precise to a runner who
            // granted Approximate before.
            add(Manifest.permission.ACCESS_COARSE_LOCATION)
            add(Manifest.permission.BODY_SENSORS)
            // Needed for `TYPE_STEP_COUNTER` on API 29+. Granting is not
            // blocking — the step flow is silent if the user denies.
            add(Manifest.permission.ACTIVITY_RECOGNITION)
            // The recording service's ongoing notification IS the
            // runner's way back into a live run from the watch face. On
            // API 33+ it is withheld from the shade until this is
            // granted — declaring it in the manifest is not enough, and
            // the service posts one either way, so the failure is
            // invisible from inside the app.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                add(Manifest.permission.POST_NOTIFICATIONS)
            }
        }.toTypedArray()
    }
    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestMultiplePermissions(),
    ) { granted ->
        val outcome = permissionOutcome(granted)
        if (shouldInterruptForCosts(outcome, degradedNoticeShown)) {
            if (outcome.canStart) degradedNoticeShown = true
            permissionNotice = outcome
        } else if (outcome.canStart) {
            showCountdown = true
        }
    }
    // Fetch tiles around the runner's last-known location as the countdown
    // starts, so the map under its digit has streets to show.
    LaunchedEffect(showCountdown) {
        if (showCountdown) vm.prefetchTilesForRunStart()
    }

    // Hoisted so the clock can scroll away with the pre-run list instead of
    // sitting on top of the chip passing under it.
    val preRunListState = rememberScalingLazyListState(initialCenterItemIndex = 0)

    DuskTheme {
        Scaffold(
            timeText = {
                // `scrollAway` keys on the CENTRE item, and the pre-run list is
                // top-anchored, so it read the list at rest as already scrolled
                // and hid the clock. "Has scrolled off the top" is the question.
                val scrolled = state.stage == Stage.PreRun && preRunListState.canScrollBackward
                // The running and summary faces carry their own clock, as the
                // first line of the stats stack: the curved one would sit on
                // the route-progress ring.
                val ownClock = state.stage == Stage.Running || state.stage == Stage.Paused ||
                    state.stage == Stage.PostRun
                AnimatedVisibility(visible = !scrolled && !ownClock, enter = fadeIn(), exit = fadeOut()) {
                    TimeText()
                }
            },
            // A vignette is for a list scrolling under the bezel. PreRun's
            // bottom edge is the brand Start button, which a bottom vignette
            // would only muddy; the running and summary faces do not scroll,
            // and one would dim the progress ring.
            vignette = {
                when (state.stage) {
                    Stage.PreRun -> Vignette(vignettePosition = VignettePosition.Top)
                    Stage.Running, Stage.Paused, Stage.PostRun -> Unit
                    else -> Vignette(vignettePosition = VignettePosition.TopAndBottom)
                }
            },
        ) {
            when (state.stage) {
                Stage.PreRun -> {
                    var batteryHelp by remember { mutableStateOf(false) }
                    var calibrationOpen by remember { mutableStateOf(false) }
                    // Auto-dismiss the instruction card when the user has
                    // actually granted the exemption — VM state flips from
                    // `batteryOptimised = true` → `false`.
                    LaunchedEffect(state.batteryOptimised) {
                        if (!state.batteryOptimised) batteryHelp = false
                    }
                    val notice = permissionNotice
                    var settingsUnavailable by remember { mutableStateOf(false) }
                    val canOpenSettings = remember(settingsUnavailable) {
                        !settingsUnavailable && AppSettings.canOpen(activity)
                    }
                    if (BuildConfig.DEBUG && calibrationOpen) {
                        LineCalibrationScreen(
                            capture = LineCalibrationCapture.shared,
                            sampleServerClock = { vm.sampleServerClock() },
                            lastPosition = { vm.lastKnownPosition() },
                            onClose = { calibrationOpen = false },
                        )
                    } else if (notice != null) {
                        PermissionNotice(
                            outcome = notice,
                            canOpenSettings = canOpenSettings,
                            onOpenSettings = {
                                // A chip that resolved but then failed to
                                // launch disappears rather than staying as a
                                // second dead affordance; the written steps
                                // below it are the path that always works.
                                if (!AppSettings.open(activity)) {
                                    settingsUnavailable = true
                                }
                            },
                            onAskAgain = {
                                permissionNotice = null
                                permissionLauncher.launch(requestedPermissions)
                            },
                            onStartAnyway = {
                                permissionNotice = null
                                showCountdown = true
                            },
                            onClose = { permissionNotice = null },
                        )
                    } else if (batteryHelp) {
                        BatteryInstructions(
                            // Samsung One UI Watch: the auto-open intent is a
                            // no-op, so lead with the Galaxy Wearable manual
                            // path and hide the dead button (persona #35).
                            samsung = BatteryOptimization.recommendsManualGuidance(),
                            onTryAutoOpen = {
                                BatteryOptimization.requestExemption(activity)
                            },
                            onClose = { batteryHelp = false },
                        )
                    } else {
                        PreRunScreen(
                            queuedCount = state.queuedCount,
                            queueUnreadable = state.queueUnreadable,
                            rejectedCount = state.rejectedRunIds.size,
                            syncBlockedBy = state.syncBlockedBy,
                            syncing = state.syncing,
                            authed = state.authed,
                            authFault = state.authFault,
                            online = state.online,
                            batteryOptimised = state.batteryOptimised,
                            batteryPercent = state.batteryPercent,
                            pendingRecoveryDistance = state.pendingRecovery?.distanceM,
                            preferredUnit = state.preferredUnit,
                            activityType = state.activityType,
                            activeRace = state.activeRace,
                            onToggleAttempt = vm::toggleAttempt,
                            selectedRouteName = state.selectedRoute?.name,
                            selectedRouteWaypoints = state.selectedRoute?.toLatLngs() ?: emptyList(),
                            targetPaceSecPerKm = state.targetPaceSecPerKm,
                            todaysWorkout = state.todaysWorkout,
                            followWorkout = state.followWorkout,
                            onToggleWorkout = vm::toggleFollowWorkout,
                            onCycleActivity = {
                                val order = listOf("run", "walk", "hike", "cycle")
                                val next = order[(order.indexOf(state.activityType) + 1) % order.size]
                                vm.setActivityType(next)
                            },
                            onCyclePace = vm::cycleTargetPace,
                            onOpenRoutePicker = vm::openRoutePicker,
                            onStart = {
                                permissionLauncher.launch(requestedPermissions)
                            },
                            onSignIn = vm::openSignIn,
                            onSignOut = vm::signOut,
                            onFixBattery = { batteryHelp = true },
                            onRecover = vm::recoverCheckpoint,
                            onDiscardRecovery = vm::discardCheckpoint,
                            onSync = vm::sync,
                            onDiscardRejected = vm::discardRejectedRuns,
                            onOpenCalibration = if (BuildConfig.DEBUG) {
                                { calibrationOpen = true }
                            } else {
                                null
                            },
                            listState = preRunListState,
                        )
                    }
                }
                Stage.SignIn -> SignInScreen(
                    authFault = state.authFault,
                    loading = state.signInLoading,
                    onSubmit = vm::signInWithEmail,
                    onCancel = vm::cancelSignIn,
                )
                Stage.Running, Stage.Paused -> RunningScreen(
                    elapsedMs = state.elapsedMs,
                    distanceM = state.distanceM,
                    paceSecPerKm = state.paceSecPerKm,
                    preferredUnit = state.preferredUnit,
                    bpm = state.bpm,
                    hrAvailability = state.hrAvailability,
                    hrZoneCutoffs = state.hrZoneCutoffs,
                    lapCount = state.lapCount,
                    paused = state.stage == Stage.Paused,
                    locationAvailable = state.locationAvailable,
                    // `distanceM == 0.0` is the poor man's "no point yet"
                    // check — the recorder only moves the counter when
                    // GPS has delivered its first usable fix. Combined
                    // with `locationAvailable=false` it tells us the run
                    // is indoor / no-GPS rather than mid-run signal loss.
                    noGpsYet = state.distanceM == 0.0,
                    offRouteDistanceM = state.offRouteDistanceM,
                    routeRemainingM = state.routeRemainingM,
                    routeWaypoints = state.routeWaypoints,
                    ambient = isAmbient,
                    raceRun = state.raceRun,
                    raceToStartM = state.raceToStartM,
                    workoutView = state.workoutView,
                    courseCue = state.courseCue,
                    onPause = vm::pause,
                    onResume = vm::resume,
                    onLap = vm::markLap,
                    onStop = vm::stop,
                )
                Stage.PostRun -> PostRunScreen(
                    summary = state.lastRunSummary,
                    bodyWeightKg = state.bodyWeightKg,
                    showCalories = state.showCalories,
                    preferredUnit = state.preferredUnit,
                    synced = state.thisRunSynced,
                    syncing = state.syncing,
                    syncFault = state.syncFault,
                    authed = state.authed,
                    onSync = vm::sync,
                    onSignIn = vm::openSignIn,
                    onStartNext = vm::startNextRun,
                    onDiscard = vm::discard,
                    courseCue = state.courseCue,
                )
                Stage.RoutePicker -> RoutePickerScreen(
                    routes = state.courses.map { it.asRoute() } + state.routes,
                    selectedId = state.selectedRoute?.id,
                    loading = state.routesLoading,
                    unavailable = state.routesUnavailable,
                    preferredUnit = state.preferredUnit,
                    onPick = vm::selectRoute,
                    onClear = vm::clearSelectedRoute,
                    onCancel = vm::closeRoutePicker,
                )
            }

            if (showCountdown) {
                CountdownOverlay(
                    routeWaypoints = state.selectedRoute?.toLatLngs() ?: emptyList(),
                    previewLatLng = state.lastKnownLatLng,
                    onComplete = {
                        showCountdown = false
                        vm.start()
                    },
                    onCancel = { showCountdown = false },
                )
            }
        }
    }
}

/// Full-screen 3-2-1 countdown shown between permission grant and the
/// ViewModel's `start()`. A tap anywhere cancels and returns to PreRun.
///
/// The route, or the streets around the last-known fix
/// (`prefetchTilesForRunStart`), show behind the digit. The running screen
/// that follows draws no map.
@Composable
private fun CountdownOverlay(
    routeWaypoints: List<com.runapp.watchwear.recording.RouteMath.LatLng>,
    previewLatLng: com.runapp.watchwear.recording.RouteMath.LatLng?,
    onComplete: () -> Unit,
    onCancel: () -> Unit,
) {
    var count by remember { mutableIntStateOf(3) }
    LaunchedEffect(Unit) {
        // 3 → 2 → 1, one second each, then fire `onComplete`.
        for (n in 3 downTo 1) {
            count = n
            delay(1000L)
        }
        onComplete()
    }
    val cancelCountdownCd = stringResource(R.string.cd_cancel_countdown)
    Box(
        modifier = Modifier
            .fillMaxSize()
            .clickable(onClick = onCancel)
            .semantics {
                contentDescription = cancelCountdownCd
                role = Role.Button
            },
        contentAlignment = Alignment.Center,
    ) {
        // Map underlay: route polyline + tiles centred on the
        // last-known fix so the runner sees the streets they're
        // about to run while the digit plays. When neither a route
        // nor a fix exists yet (cold launch indoor / no GPS), the
        // mini-map's own midnight background takes over.
        if (routeWaypoints.isNotEmpty() || previewLatLng != null) {
            RouteMiniMap(
                route = routeWaypoints,
                current = previewLatLng,
                modifier = Modifier.fillMaxSize(),
                clipShape = androidx.compose.ui.graphics.RectangleShape,
            )
        } else {
            // Fall back to the old solid-black backdrop so the digit
            // pops on watches with no last-known location yet.
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.92f)),
            )
        }
        // Soft scrim only behind the digit so the map stays visible
        // around the edges. 0.45 alpha is enough that the digit's
        // strokes don't have to fight tile contrast, much less than
        // the old 0.92 that hid the map entirely.
        if (routeWaypoints.isNotEmpty() || previewLatLng != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.45f)),
            )
        }
        Text(
            count.toString(),
            style = MaterialTheme.typography.display1.copy(
                shadow = Shadow(Color.Black.copy(alpha = 0.8f), Offset(0f, 2f), 8f),
            ),
            color = DuskPalette.mist,
            fontSize = 84.sp,
        )
    }
}

/// Full-screen instruction card explaining how to grant battery-opt
/// exemption. Replaces a silent `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
/// intent launch — on many Wear OS builds that intent resolves but the
/// actual Activity is a no-op stub. The card gives the user a reliable
/// manual path plus a "Try auto-open" button for watches where the
/// intent does work.
@Composable
private fun BatteryInstructions(
    samsung: Boolean,
    onTryAutoOpen: () -> Unit,
    onClose: () -> Unit,
) {
    val listState = rememberScalingLazyListState()
    // Rotary bezel / crown drives the scroll (Galaxy Watch physical
    // bezel, Pixel Watch crown). Without this the only way down a list
    // longer than the screen is a touch drag. Persona samsung #32.
    val rotaryFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { rotaryFocus.requestFocus() }
    Box(modifier = Modifier.fillMaxSize()) {
        ScalingLazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .rotaryScrollable(
                    RotaryScrollableDefaults.behavior(scrollableState = listState),
                    focusRequester = rotaryFocus,
                ),
            state = listState,
            horizontalAlignment = Alignment.CenterHorizontally,
            autoCentering = AutoCenteringParams(itemIndex = 0),
            contentPadding = PaddingValues(horizontal = 14.dp),
        ) {
            item {
                Text(
                    stringResource(R.string.battery_allow_background),
                    style = MaterialTheme.typography.title3,
                    textAlign = TextAlign.Center,
                )
            }
            item {
                Text(
                    if (samsung) {
                        stringResource(R.string.battery_samsung_summary)
                    } else {
                        stringResource(R.string.battery_stock_summary)
                    },
                    style = MaterialTheme.typography.caption2,
                    color = DuskPalette.mistMuted,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(vertical = 6.dp),
                )
            }
            // The Galaxy Wearable manual step is the primary (and on Samsung,
            // the only working) path — show it prominently first.
            item {
                Text(
                    if (samsung) {
                        stringResource(R.string.battery_samsung_steps)
                    } else {
                        stringResource(R.string.battery_stock_steps)
                    },
                    style = MaterialTheme.typography.caption2,
                    color = DuskPalette.mist,
                    textAlign = TextAlign.Start,
                    modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                )
            }
            // Stock Wear OS exposes an on-watch settings path + a working
            // auto-open shortcut. On Samsung both are no-ops, so we suppress
            // them rather than offer a button that silently does nothing.
            if (!samsung) {
                item {
                    Text(
                        stringResource(R.string.battery_on_watch_steps),
                        style = MaterialTheme.typography.caption3,
                        color = DuskPalette.mistMuted,
                        textAlign = TextAlign.Start,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                    )
                }
                item {
                    Chip(
                        onClick = onTryAutoOpen,
                        label = {
                            Text(
                                stringResource(R.string.battery_try_auto_open),
                                style = MaterialTheme.typography.caption2,
                            )
                        },
                        colors = ChipDefaults.secondaryChipColors(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            item {
                Chip(
                    onClick = onClose,
                    label = { Text(stringResource(R.string.done)) },
                    colors = ChipDefaults.primaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        PositionIndicator(scalingLazyListState = listState)
    }
}

/// Full-screen card shown when the GO tap's permission dialog came back
/// with something declined. One line per capability actually lost, then
/// the routes back: ask again (the system still prompts until a second
/// refusal), the app's own permission screen where the watch has one, and
/// the written path that works on every build.
///
/// `Start anyway` appears only when location survived — a run without it
/// records the clock and nothing else, so offering to start one would be
/// the dead GO button again wearing a different label.
@Composable
private fun PermissionNotice(
    outcome: PermissionOutcome,
    canOpenSettings: Boolean,
    onOpenSettings: () -> Unit,
    onAskAgain: () -> Unit,
    onStartAnyway: () -> Unit,
    onClose: () -> Unit,
) {
    val listState = rememberScalingLazyListState()
    val rotaryFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { rotaryFocus.requestFocus() }
    Box(modifier = Modifier.fillMaxSize()) {
        ScalingLazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .rotaryScrollable(
                    RotaryScrollableDefaults.behavior(scrollableState = listState),
                    focusRequester = rotaryFocus,
                ),
            state = listState,
            horizontalAlignment = Alignment.CenterHorizontally,
            autoCentering = AutoCenteringParams(itemIndex = 0),
            contentPadding = PaddingValues(horizontal = 14.dp),
        ) {
            item {
                Text(
                    stringResource(
                        when {
                            outcome.canStart -> R.string.perm_title_degraded
                            PermissionCost.PreciseLocation in outcome.costs ->
                                R.string.perm_title_precise
                            else -> R.string.perm_title_blocked
                        }
                    ),
                    style = MaterialTheme.typography.title3,
                    textAlign = TextAlign.Center,
                )
            }
            items(outcome.costs.size) { i ->
                Text(
                    stringResource(permissionCostLabel(outcome.costs[i])),
                    style = MaterialTheme.typography.caption2,
                    color = DuskPalette.mist,
                    textAlign = TextAlign.Start,
                    modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                )
            }
            item {
                Text(
                    stringResource(R.string.perm_watch_steps),
                    style = MaterialTheme.typography.caption3,
                    color = DuskPalette.mistMuted,
                    textAlign = TextAlign.Start,
                    modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                )
            }
            item {
                Chip(
                    onClick = onAskAgain,
                    label = {
                        Text(
                            stringResource(R.string.perm_try_again),
                            style = MaterialTheme.typography.caption2,
                        )
                    },
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (canOpenSettings) {
                item {
                    Chip(
                        onClick = onOpenSettings,
                        label = {
                            Text(
                                stringResource(R.string.perm_open_settings),
                                style = MaterialTheme.typography.caption2,
                            )
                        },
                        colors = ChipDefaults.secondaryChipColors(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            if (outcome.canStart) {
                item {
                    Chip(
                        onClick = onStartAnyway,
                        label = {
                            Text(
                                stringResource(R.string.perm_start_anyway),
                                style = MaterialTheme.typography.caption2,
                            )
                        },
                        colors = ChipDefaults.primaryChipColors(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            item {
                Chip(
                    onClick = onClose,
                    label = { Text(stringResource(R.string.done)) },
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        PositionIndicator(scalingLazyListState = listState)
    }
}

private fun permissionCostLabel(cost: PermissionCost): Int = when (cost) {
    PermissionCost.Location -> R.string.perm_cost_location
    PermissionCost.PreciseLocation -> R.string.perm_cost_precise_location
    PermissionCost.HeartRate -> R.string.perm_cost_heart_rate
    PermissionCost.Steps -> R.string.perm_cost_steps
    PermissionCost.OngoingNotification -> R.string.perm_cost_notification
}

@Composable
internal fun PreRunScreen(
    queuedCount: Int,
    queueUnreadable: Boolean,
    rejectedCount: Int,
    syncBlockedBy: com.runapp.watchwear.SyncFault?,
    syncing: Boolean,
    authed: Boolean,
    authFault: com.runapp.watchwear.AuthFault?,
    online: Boolean,
    batteryOptimised: Boolean,
    batteryPercent: Int?,
    activeRace: com.runapp.watchwear.ActiveRaceState?,
    onToggleAttempt: () -> Unit,
    pendingRecoveryDistance: Double?,
    preferredUnit: com.runapp.watchwear.recording.DistanceUnit,
    activityType: String,
    selectedRouteName: String?,
    selectedRouteWaypoints: List<com.runapp.watchwear.recording.RouteMath.LatLng>,
    targetPaceSecPerKm: Int?,
    todaysWorkout: com.runapp.watchwear.workout.PushedWorkout?,
    followWorkout: Boolean,
    onToggleWorkout: () -> Unit,
    onCycleActivity: () -> Unit,
    onCyclePace: () -> Unit,
    onOpenRoutePicker: () -> Unit,
    onStart: () -> Unit,
    onSignIn: () -> Unit,
    onSignOut: () -> Unit,
    onFixBattery: () -> Unit,
    onRecover: () -> Unit,
    onDiscardRecovery: () -> Unit,
    onSync: () -> Unit,
    onDiscardRejected: () -> Unit,
    onOpenCalibration: (() -> Unit)?,
    listState: ScalingLazyListState,
) {
    // Recovery prompt takes precedence — user has unsaved-run state from
    // a previous app kill. Show that exclusively until they decide.
    if (pendingRecoveryDistance != null) {
        // Scrollable because the decision has to stay REACHABLE, not because
        // the content is long: the title, the distance and two 52 dp chips
        // already measure past the ~152 dp a 192 dp round watch leaves inside
        // this padding, so Discard was the part falling off the bottom edge
        // with no way to reach it — and the unreadable line below adds to it.
        // Centred while it fits, so nothing moves on the common path, and
        // rotary-wired so the bezel/crown reaches it like every other
        // scrolling surface here (decisions § 1154).
        val recoveryScroll = rememberScrollState()
        val rotaryFocus = remember { FocusRequester() }
        LaunchedEffect(Unit) { rotaryFocus.requestFocus() }
        // Discard destroys the run's only durable record — while the queue
        // does not hold it, the checkpoint IS the run (decisions § 1107) — so
        // it is behind the estate's two-press confirm rather than one tap.
        // The arm is announced, and it lapses on its own so a runner who put
        // the watch down does not come back to a live destructive control.
        var discardArmedAtMs by remember { mutableStateOf<Long?>(null) }
        LaunchedEffect(discardArmedAtMs) {
            val armedAt = discardArmedAtMs ?: return@LaunchedEffect
            delay(CONFIRM_WINDOW_MS)
            if (discardArmedAtMs == armedAt) discardArmedAtMs = null
        }
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(
                modifier = Modifier
                    .padding(20.dp)
                    .verticalScroll(recoveryScroll)
                    .rotaryScrollable(
                        RotaryScrollableDefaults.behavior(scrollableState = recoveryScroll),
                        focusRequester = rotaryFocus,
                    ),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(stringResource(R.string.recover_unsaved_run), style = MaterialTheme.typography.title3, textAlign = TextAlign.Center)
                Spacer(Modifier.height(4.dp))
                Text(
                    distanceRecordedLabel(pendingRecoveryDistance, preferredUnit),
                    style = MaterialTheme.typography.caption2,
                    color = DuskPalette.mistMuted,
                )
                // The one condition under which "Save it" cannot work, said
                // out loud. `recoverCheckpoint` re-grades on the tap and an
                // unreadable queue grades `Ignore` — nothing is queued and
                // nothing is cleared, correctly, because `store.save` reads
                // the same file the grade could not (decisions § 1107). The
                // tap was therefore silent: this prompt is a takeover and
                // `syncError` renders on `PostRunScreen`, a screen the runner
                // cannot be on. Disabled rather than left tappable-and-inert,
                // because an affordance that does nothing reads as a broken
                // app rather than as a fault that will clear — and it does
                // clear: `observeQueue` retries the read on its own, and the
                // chip re-enables the moment it succeeds. Discard stays live
                // on purpose. It is the only way off a screen with no Start
                // button, and stranding a runner who wants to record NOW
                // behind a corrupt file would cost them the next run as well
                // as this one.
                if (queueUnreadable) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        stringResource(R.string.sync_queue_unreadable),
                        style = MaterialTheme.typography.caption3,
                        color = DuskPalette.warning,
                        textAlign = TextAlign.Center,
                    )
                }
                Spacer(Modifier.height(8.dp))
                Chip(
                    onClick = onRecover,
                    enabled = !queueUnreadable,
                    label = { Text(stringResource(R.string.save_it)) },
                    colors = ChipDefaults.primaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (discardArmedAtMs != null) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        pluralStringResource(R.plurals.discard_stake, 1),
                        style = MaterialTheme.typography.caption3,
                        color = DuskPalette.warning,
                        textAlign = TextAlign.Center,
                    )
                }
                Spacer(Modifier.height(4.dp))
                Chip(
                    onClick = {
                        val now = System.currentTimeMillis()
                        when (confirmPress(discardArmedAtMs, now)) {
                            ConfirmPress.Armed -> discardArmedAtMs = now
                            ConfirmPress.Confirmed -> {
                                discardArmedAtMs = null
                                onDiscardRecovery()
                            }
                        }
                    },
                    label = {
                        Text(
                            stringResource(
                                if (discardArmedAtMs != null) R.string.discard_confirm
                                else R.string.discard
                            )
                        )
                    },
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            PositionIndicator(scrollState = recoveryScroll)
        }
        return
    }

    // One scrolling list of label-plus-value chips under a separately anchored
    // Start. Start is NOT a list item: it is pinned to the bottom bezel by its
    // own `align`, so however much status text stacks up above, it can only
    // scroll the list — never push Start off-frame, which is what the old
    // region-anchored Box existed to prevent (a selected route once shoved
    // Start into the TimeText). The list owns overflow instead of clipping it
    // at the bezel, and the bezel / crown scroll it like every other list here.
    val listFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { listFocus.requestFocus() }
    val density = LocalDensity.current
    // Sized from the screen, not fixed: the setting rows start under the
    // clock, are as tall as lets Activity, Pace and Route all sit above Start,
    // and are as narrow as a round face needs for the first row's ends to
    // clear the bezel there (`preRunRows`; Play's watch-shapes check,
    // 2026-12-06).
    val configuration = LocalConfiguration.current
    val screenDp = configuration.screenWidthDp.toFloat()
    val compactStart = screenDp < COMPACT_FACE_DP
    var startHeight by remember {
        mutableStateOf(
            if (compactStart) BrandEdgeButtonDefaults.CompactMinHeight else BrandEdgeButtonDefaults.MinHeight,
        )
    }
    val rows = preRunRows(screenDp, startHeight.value, configuration.isScreenRound)
    val sidePadding = rows.side.dp
    val topPadding = rows.top.dp
    val routeSelected = authed && selectedRouteWaypoints.isNotEmpty()
    val statusChipColors = ChipDefaults.secondaryChipColors(
        backgroundColor = MaterialTheme.colors.surface,
        contentColor = MaterialTheme.colors.onSurface,
    )
    val warningChipColors = ChipDefaults.secondaryChipColors(
        backgroundColor = MaterialTheme.colors.surface,
        contentColor = DuskPalette.warning,
    )
    // Five facts compete for the one status slot and WHICH of them wins is
    // decided by `syncChipState`, not by the order of the branches below — a
    // precedence expressed as source order can only be asserted by reading the
    // source back, which is what three separate guard files were doing without
    // any of them able to evaluate it.
    val syncSlot = syncChipState(
        queueUnreadable = queueUnreadable,
        rejectedCount = rejectedCount,
        queuedCount = queuedCount,
        syncBlockedBy = syncBlockedBy,
        online = online,
        authed = authed,
    )
    // The plain home: nothing above the three setting rows. When they also
    // fit above Start, the list at rest shows exactly those rows, whole, and
    // whatever follows (route preview, Sign out) starts below the fold.
    val restsOnRows = rows.fits && authed && syncSlot == SyncChipState.Silent &&
        activeRace == null && todaysWorkout == null &&
        (batteryPercent == null ||
            batteryPercent >= com.runapp.watchwear.system.BatteryStatus.LOW_THRESHOLD_PERCENT)
    Box(modifier = Modifier.fillMaxSize()) {
        ScalingLazyColumn(
            // The list ends where Start begins rather than running underneath
            // it. Whenever a row can be cut by that edge (the list is
            // scrolled, or holds more than fits) it fades out over its last
            // stretch: a hard cut there left half a chip's text showing beside
            // Start's curved top, which reads as content cut off at the bezel
            // (Play, 2026-12-06). At rest on the plain home nothing is cut,
            // and a fade would only dim the Route row.
            modifier = Modifier
                .fillMaxSize()
                .padding(bottom = startHeight)
                .then(
                    if (!restsOnRows || listState.canScrollBackward) {
                        Modifier.fadeOutBottom(PRE_RUN_LIST_FADE)
                    } else {
                        Modifier
                    },
                )
                .rotaryScrollable(
                    RotaryScrollableDefaults.behavior(scrollableState = listState),
                    focusRequester = listFocus,
                ),
            state = listState,
            // Top-anchored, not centred: this is a home screen, and centring
            // the first item is what left the upper third of the face empty.
            autoCentering = null,
            // No edge scaling: a row shrunk and dimmed as it nears Start read
            // as half hidden under it.
            scalingParams = ScalingLazyColumnDefaults.scalingParams(edgeScale = 1f, edgeAlpha = 1f),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(rows.gap.dp),
            contentPadding = PaddingValues(
                start = sidePadding,
                end = sidePadding,
                top = topPadding,
                bottom = 8.dp,
            ),
        ) {
            if (syncSlot != SyncChipState.Silent) item(key = "sync") {
                when (syncSlot) {
                    SyncChipState.Unreadable -> {
                        // The queue read failed, so there is no count to state and
                        // "Sync ?" would be worse than the silence it replaces. What
                        // the runner needs is not the number — it is the one
                        // affordance that can recover the queue, which is exactly
                        // what the counted chip's `queuedCount > 0` gate withheld on
                        // the only condition that guarantees the count is wrong.
                        //
                        // It occupies the counted chip's own slot, so nothing else
                        // moves, and it states no figure it cannot support. NOT
                        // gated on `online`: the read is a local file open and the
                        // network is not a party to whether it succeeds, so
                        // disabling it offline would withhold the recovery path for
                        // a purely local fault. Still gated on `authed`, because
                        // `drainQueue` bails before reading anything without a
                        // session. The warning colour is not the only signal — the
                        // label differs from the counted one and the content
                        // description carries the whole sentence (decisions § 1104).
                        val unreadableCd = stringResource(R.string.cd_sync_unreadable_retry)
                        CompactChip(
                            onClick = onSync,
                            enabled = !syncing,
                            label = {
                                if (syncing) {
                                    CircularProgressIndicator(
                                        strokeWidth = 1.5.dp,
                                        modifier = Modifier.size(12.dp),
                                        indicatorColor = DuskPalette.warning,
                                    )
                                } else {
                                    Text(
                                        stringResource(R.string.sync_retry),
                                        style = MaterialTheme.typography.caption2,
                                        maxLines = 1,
                                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                                    )
                                }
                            },
                            colors = warningChipColors,
                            modifier = Modifier
                                .semantics { contentDescription = unreadableCd },
                        )
                    }
                    SyncChipState.Rejected -> {
                        // The server has permanently refused these entries — a
                        // 400/404/409/422 that no retry moves. They stay queued by
                        // design (§ 17: dropping one silently loses a run), so the
                        // counted chip's own claim is the one thing this state makes
                        // false: it offers a Sync that reports success on every tap
                        // while the count it states never falls. It therefore yields
                        // the slot, exactly as it does to the unreadable chip
                        // (decisions § 1104), and for the same reason — the figure is
                        // right and the sentence around it is not.
                        //
                        // Yielding costs the manual Sync of any run queued behind the
                        // stuck ones, and that is the intended order: the entry that
                        // cannot move is what the runner has to clear first, and once
                        // they have, the counted chip is back with the rest.
                        //
                        // Destructive, so the estate's two-press confirm guards it
                        // (decisions § 1253) — the first tap arms and relabels, the
                        // second discards, and the arm lapses on its own so a watch
                        // put down does not come back one tap from destroying a run.
                        // The label carries the count in both states because the
                        // runner is agreeing to a number, and `discard_stake` renders
                        // only while armed so the screen states no stake for a run
                        // nobody is discarding. It takes the count too: the caption is
                        // a predicate about the runs, so French, Spanish and Portuguese
                        // inflect it (decisions § 1389).
                        var discardArmedAtMs by remember { mutableStateOf<Long?>(null) }
                        LaunchedEffect(discardArmedAtMs) {
                            val armedAt = discardArmedAtMs ?: return@LaunchedEffect
                            delay(CONFIRM_WINDOW_MS)
                            if (discardArmedAtMs == armedAt) discardArmedAtMs = null
                        }
                        // A drain that lands between the arm and the confirm changes
                        // what the second tap would destroy. Disarm rather than let it
                        // commit to a set the runner never saw.
                        LaunchedEffect(rejectedCount) { discardArmedAtMs = null }
                        val armed = discardArmedAtMs != null
                        val rejectedCd = if (armed) {
                            pluralStringResource(
                                R.plurals.cd_sync_rejected_confirm, rejectedCount, rejectedCount
                            )
                        } else {
                            pluralStringResource(R.plurals.cd_sync_rejected, rejectedCount, rejectedCount)
                        }
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            CompactChip(
                                onClick = {
                                    val now = System.currentTimeMillis()
                                    when (confirmPress(discardArmedAtMs, now)) {
                                        ConfirmPress.Armed -> discardArmedAtMs = now
                                        ConfirmPress.Confirmed -> {
                                            discardArmedAtMs = null
                                            onDiscardRejected()
                                        }
                                    }
                                },
                                label = {
                                    Text(
                                        if (armed) {
                                            stringResource(R.string.sync_rejected_discard, rejectedCount)
                                        } else {
                                            pluralStringResource(
                                                R.plurals.sync_rejected, rejectedCount, rejectedCount
                                            )
                                        },
                                        style = MaterialTheme.typography.caption2,
                                        maxLines = 1,
                                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                                    )
                                },
                                colors = warningChipColors,
                                modifier = Modifier
                                    .semantics { contentDescription = rejectedCd },
                            )
                            if (armed) {
                                Text(
                                    pluralStringResource(R.plurals.discard_stake, rejectedCount),
                                    style = MaterialTheme.typography.caption3,
                                    color = DuskPalette.warning,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                    SyncChipState.SignInRequired -> {
                        // The one stop the counted chip cannot describe and must
                        // not offer. `classifyDrainError` reads a 401 as
                        // `RetryAfterRefresh`; when the refresh itself is refused,
                        // the pass ends with `SyncFault.SignInRequired` and every
                        // tap on "Retry N" re-runs the same drain, 401s again and
                        // fails the same refresh — an affordance that is enabled,
                        // fires, and cannot ever succeed (decisions § 1544).
                        //
                        // So this one TAKES the slot where a transient only
                        // relabels it (§ 1390). The drain that follows a successful
                        // sign-in is automatic (`signInWithEmailInternal` forces
                        // one), so nothing is lost by spending the slot.
                        //
                        // Same three signals as its neighbours: a label that is
                        // not the counted one, the warning colour, and a content
                        // description carrying the sentence and the count that
                        // neither the label nor the colour can hold.
                        val signInCd = pluralStringResource(
                            R.plurals.cd_sync_sign_in_required, queuedCount, queuedCount
                        )
                        CompactChip(
                            onClick = onSignIn,
                            enabled = !syncing,
                            label = {
                                if (syncing) {
                                    CircularProgressIndicator(
                                        strokeWidth = 1.5.dp,
                                        modifier = Modifier.size(12.dp),
                                        indicatorColor = DuskPalette.warning,
                                    )
                                } else {
                                    Text(
                                        stringResource(R.string.sign_in),
                                        style = MaterialTheme.typography.caption2,
                                        maxLines = 1,
                                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                                    )
                                }
                            },
                            colors = warningChipColors,
                            modifier = Modifier
                                .semantics { contentDescription = signInCd },
                        )
                    }
                    SyncChipState.Queued, SyncChipState.RetryQueued -> {
                        // Tappable so the runner can force a retry — the queue
                        // also drains automatically on every connectivity edge
                        // and on app cold-start, but if the user just got home
                        // and wants their run synced *now*, waiting for a network
                        // event is the wrong feel. While the drain is in flight
                        // the label becomes a small spinner; offline / unauthed
                        // keep the chip disabled because retrying is guaranteed
                        // to fail until the network or session comes back.
                        //
                        // …and it is also where a TRANSIENT failure gets said. A
                        // 5xx or a dead socket left this screen silent while
                        // `drainBackoff` was armed behind it (decisions § 1390).
                        // It is the SAME chip rather than another branch because
                        // Sync is still the useful affordance during a transient,
                        // and it is a label change, not only a colour: the label
                        // states the action, the warning colour marks it, and the
                        // content description carries the sentence neither can
                        // hold — the three-signal shape § 1104 settled.
                        //
                        // Which of the two this is, `syncChipState` has already
                        // decided — including the `online` conjunction behind it,
                        // because offline the chip is already disabled and a dimmed
                        // control reading "Retry" invites a tap that cannot fire.
                        val syncFailedNow = syncSlot == SyncChipState.RetryQueued
                        val syncCd = if (syncFailedNow) {
                            pluralStringResource(R.plurals.cd_sync_failed_retry, queuedCount, queuedCount)
                        } else {
                            pluralStringResource(R.plurals.cd_sync_queued, queuedCount, queuedCount)
                        }
                        CompactChip(
                            onClick = onSync,
                            enabled = online && authed && !syncing,
                            label = {
                                if (syncing) {
                                    CircularProgressIndicator(
                                        strokeWidth = 1.5.dp,
                                        modifier = Modifier.size(12.dp),
                                        indicatorColor = if (syncFailedNow) {
                                            DuskPalette.warning
                                        } else {
                                            DuskPalette.mist
                                        },
                                    )
                                } else {
                                    Text(
                                        stringResource(
                                            if (syncFailedNow) R.string.sync_retry_count
                                            else R.string.sync_count,
                                            queuedCount,
                                        ),
                                        style = MaterialTheme.typography.caption2,
                                        maxLines = 1,
                                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                                    )
                                }
                            },
                            colors = if (syncFailedNow) warningChipColors else statusChipColors,
                            modifier = Modifier
                                .semantics { contentDescription = syncCd },
                        )
                    }
                    SyncChipState.Offline -> {
                        Text(
                            stringResource(R.string.offline),
                            style = MaterialTheme.typography.caption2,
                            color = DuskPalette.warning,
                        )
                    }
                    SyncChipState.Silent -> Unit
                }
            }
            if (!authed) {
                // NOT `offline`. A runner who has never signed in on the wrist
                // is usually perfectly online, and telling them the watch is
                // offline sends them to check Bluetooth while the affordance
                // that actually fixes it -- the Sign in chip, immediately below
                // -- is the one they walk away from.
                item(key = "signed-out") {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(
                            stringResource(R.string.not_signed_in),
                            style = MaterialTheme.typography.caption2,
                            color = DuskPalette.warning,
                            textAlign = TextAlign.Center,
                        )
                        if (authFault != null) {
                            Text(
                                stringResource(com.runapp.watchwear.authFaultMessage(authFault)),
                                style = MaterialTheme.typography.caption3,
                                color = DuskPalette.error,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                }
                // Signing in is the one thing a signed-out watch needs before it
                // can sync, so it leads the list rather than trailing it the way
                // Sign out does.
                item(key = "sign-in") {
                    val signInCd = stringResource(R.string.cd_sign_in)
                    Chip(
                        onClick = onSignIn,
                        label = {
                            Text(
                                stringResource(R.string.sign_in),
                                maxLines = 1,
                                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                            )
                        },
                        icon = {
                            Icon(
                                imageVector = Icons.Filled.AccountCircle,
                                contentDescription = null,
                                modifier = Modifier.size(ChipDefaults.IconSize),
                            )
                        },
                        colors = ChipDefaults.secondaryChipColors(),
                        modifier = Modifier
                            .fillMaxWidth()
                            .semantics { contentDescription = signInCd },
                    )
                }
            }
            if (batteryPercent != null &&
                batteryPercent < com.runapp.watchwear.system.BatteryStatus.LOW_THRESHOLD_PERCENT) {
                item(key = "battery-low") {
                    Text(
                        stringResource(R.string.battery_consider_charging, batteryPercent),
                        style = MaterialTheme.typography.caption2,
                        color = DuskPalette.warning,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            if (activeRace != null) {
                item(key = "race") {
                    val selfTimedOpen = activeRace.isSelfTimed && activeRace.isRunning
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(
                            when {
                                selfTimedOpen -> stringResource(R.string.race_self_timed)
                                activeRace.isArmed -> stringResource(R.string.race_armed)
                                else -> stringResource(R.string.race_live)
                            },
                            style = MaterialTheme.typography.caption1,
                            color = MaterialTheme.colors.primary,
                        )
                        val title = activeRace.eventTitle ?: stringResource(R.string.event)
                        Text(
                            when {
                                selfTimedOpen -> stringResource(R.string.race_self_timed_how, title)
                                activeRace.isArmed -> stringResource(R.string.race_wait_for_go, title)
                                else -> stringResource(R.string.race_tap_start, title)
                            },
                            style = MaterialTheme.typography.caption2,
                            color = MaterialTheme.colors.onBackground,
                            textAlign = TextAlign.Center,
                        )
                        if (selfTimedOpen) {
                            val label = if (activeRace.attemptArmed) {
                                stringResource(R.string.race_attempt_ready)
                            } else {
                                stringResource(R.string.race_attempt)
                            }
                            PreRunSettingChip(
                                label = stringResource(R.string.race_self_timed),
                                value = label,
                                contentDescription = label,
                                onClick = onToggleAttempt,
                                height = rows.rowHeight.dp,
                            )
                        }
                    }
                }
            }
            if (todaysWorkout != null) {
                item(key = "workout") {
                    val summary = workoutSummaryLabel(todaysWorkout, preferredUnit)
                    PreRunSettingChip(
                        label = stringResource(R.string.workout),
                        value = if (followWorkout) summary else stringResource(R.string.workout_off),
                        contentDescription = if (followWorkout) {
                            stringResource(R.string.cd_workout_on, summary)
                        } else {
                            stringResource(R.string.cd_workout_off)
                        },
                        onClick = onToggleWorkout,
                        height = rows.rowHeight.dp,
                    )
                }
            }
            item(key = "activity") {
                val label = activityLabel(activityType)
                PreRunSettingChip(
                    label = stringResource(R.string.activity),
                    value = label,
                    // The description carries the whole word and the action, so
                    // TalkBack says what the chip does, not only what it shows.
                    contentDescription = stringResource(R.string.cd_activity_type, label),
                    onClick = onCycleActivity,
                    height = rows.rowHeight.dp,
                )
            }
            item(key = "pace") {
                // The target is a per-kilometre figure — `cycleTargetPace` steps
                // whole km paces — so it is shown as one, unit and all, rather
                // than as a bare "5:30" a miles runner would misread.
                val pace = targetPaceSecPerKm?.let { formatPace(it.toDouble()) }
                PreRunSettingChip(
                    label = stringResource(R.string.pace),
                    value = if (pace == null) {
                        stringResource(R.string.pace_off)
                    } else {
                        stringResource(R.string.pace_per_km, pace)
                    },
                    contentDescription = if (pace == null) {
                        stringResource(R.string.cd_target_pace_off)
                    } else {
                        stringResource(R.string.cd_target_pace, pace)
                    },
                    onClick = onCyclePace,
                    height = rows.rowHeight.dp,
                )
            }
            if (authed) {
                item(key = "route") {
                    PreRunSettingChip(
                        label = stringResource(R.string.route),
                        value = if (routeSelected && selectedRouteName != null) {
                            selectedRouteName
                        } else {
                            stringResource(R.string.route_none)
                        },
                        contentDescription = if (routeSelected && selectedRouteName != null) {
                            stringResource(R.string.cd_route_selected, selectedRouteName)
                        } else {
                            stringResource(R.string.cd_choose_route)
                        },
                        onClick = onOpenRoutePicker,
                        height = rows.rowHeight.dp,
                    )
                }
            }
            if (restsOnRows) {
                item(key = "fold") {
                    Spacer(Modifier.height(rows.foldDp.dp))
                }
            }
            // The route's shape, framed whole (`current = null` fits the
            // bounds), so the runner can check it is the loop they meant before
            // tapping Start. A card in the list rather than a full-screen
            // backdrop: under a column of chips the street tiles were noise.
            if (authed && selectedRouteWaypoints.isNotEmpty()) {
                item(key = "route-preview") {
                    val routePreviewCd = stringResource(R.string.cd_route_preview_change)
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(0.8f)
                            .aspectRatio(1.6f)
                            .clip(RoundedCornerShape(24.dp))
                            .clickable(onClick = onOpenRoutePicker)
                            .semantics {
                                contentDescription = routePreviewCd
                                role = Role.Button
                            }
                    ) {
                        RouteMiniMap(
                            route = selectedRouteWaypoints,
                            current = null,
                            modifier = Modifier.fillMaxSize(),
                            clipShape = androidx.compose.ui.graphics.RectangleShape,
                        )
                    }
                }
            }
            if (batteryOptimised) {
                // Without the exemption, recording is throttled after ~10
                // minutes. A labelled chip rather than the bare "!" glyph that
                // used to sit in the corner with no name for TalkBack to read.
                item(key = "battery-fix") {
                    Chip(
                        onClick = onFixBattery,
                        label = {
                            Text(
                                stringResource(R.string.battery_allow_background),
                                maxLines = 2,
                                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                            )
                        },
                        icon = {
                            Icon(
                                imageVector = Icons.Filled.Warning,
                                contentDescription = null,
                                modifier = Modifier.size(ChipDefaults.IconSize),
                            )
                        },
                        colors = ChipDefaults.secondaryChipColors(
                            contentColor = DuskPalette.warning,
                            iconColor = DuskPalette.warning,
                        ),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            // Debug builds only: the timing-line calibration tool (#1304 § 6).
            if (onOpenCalibration != null) {
                item(key = "line-calibration") {
                    Chip(
                        onClick = onOpenCalibration,
                        label = { Text("Line calibration (debug)", maxLines = 1) },
                        colors = ChipDefaults.childChipColors(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            // Account actions are not glance material, so Sign out trails the
            // list: reachable by a scroll, never one stray tap from the home face
            // the way the old unlabelled corner icon was.
            if (authed) {
                item(key = "sign-out") {
                    Chip(
                        onClick = onSignOut,
                        label = {
                            Text(
                                stringResource(R.string.sign_out),
                                maxLines = 1,
                                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                            )
                        },
                        icon = {
                            Icon(
                                imageVector = Icons.AutoMirrored.Filled.ExitToApp,
                                contentDescription = null,
                                modifier = Modifier.size(ChipDefaults.IconSize),
                            )
                        },
                        colors = ChipDefaults.childChipColors(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        PositionIndicator(scalingLazyListState = listState)

        BrandEdgeButton(
            label = stringResource(R.string.start),
            onClick = onStart,
            compact = compactStart,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .onSizeChanged { startHeight = with(density) { it.height.toDp() } },
        )
    }
}

/// How far above Start the pre-run list fades to nothing.
private val PRE_RUN_LIST_FADE = 28.dp

/// One pre-run setting on one line: what it is on the left, what it is set to
/// now on the right. The value is the part a runner glances for, so it takes
/// the secondary accent; the whole row is one tap target with one spoken
/// description.
@Composable
private fun PreRunSettingChip(
    label: String,
    value: String,
    contentDescription: String,
    onClick: () -> Unit,
    height: androidx.compose.ui.unit.Dp,
) {
    Chip(
        onClick = onClick,
        colors = ChipDefaults.secondaryChipColors(),
        border = ChipDefaults.chipBorder(),
        contentPadding = PaddingValues(horizontal = 16.dp),
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .semantics { this.contentDescription = contentDescription },
    ) {
        Text(
            label,
            style = MaterialTheme.typography.title3,
            maxLines = 1,
            modifier = Modifier.align(Alignment.CenterVertically),
        )
        Spacer(Modifier.width(8.dp))
        Text(
            value,
            style = MaterialTheme.typography.body2,
            color = MaterialTheme.colors.secondary,
            maxLines = 1,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f).align(Alignment.CenterVertically),
        )
    }
}

/// Direct email/password sign-in for users without a paired Android phone.
///
/// Uses `BasicTextField` with explicit focus + `SoftwareKeyboardController`
/// so tapping a field raises the system keyboard in one tap (instead of
/// the three-choice picker the `RemoteInput` path forces). Requires a
/// keyboard IME installed on the watch; all Wear OS 3+ emulators and
/// retail watches have one.
@Composable
private fun SignInScreen(
    authFault: com.runapp.watchwear.AuthFault?,
    loading: Boolean,
    onSubmit: (email: String, password: String) -> Unit,
    onCancel: () -> Unit,
) {
    var email by rememberSaveable { mutableStateOf("") }
    var password by rememberSaveable { mutableStateOf("") }

    val listState = rememberScalingLazyListState()
    Box(modifier = Modifier.fillMaxSize()) {
        ScalingLazyColumn(
            modifier = Modifier.fillMaxSize(),
            state = listState,
            horizontalAlignment = Alignment.CenterHorizontally,
            contentPadding = PaddingValues(
                top = 32.dp,
                bottom = 32.dp,
                start = 12.dp,
                end = 12.dp,
            ),
        ) {
            item {
                Text(
                    stringResource(R.string.sign_in),
                    style = MaterialTheme.typography.title3,
                )
            }
            item {
                InlineTextField(
                    value = email,
                    // Lowercase on input + explicit `KeyboardCapitalization.None`
                    // on the IME options: some Wear keyboards auto-shift after
                    // `@` ("new word" heuristic), which turns `test.com` into
                    // `TEST>COM` (shift-`.` = `>`). Belt-and-suspenders so the
                    // stored email is canonicalised regardless.
                    onValueChange = { email = it.trim().lowercase() },
                    label = stringResource(R.string.email),
                    keyboardType = KeyboardType.Email,
                    // Done (not Next): Wear GBoard's right-arrow "Next" doesn't
                    // reliably commit the composing text before moving focus,
                    // which blanks the email on transition. Done (checkmark)
                    // always commits. User taps Password field manually after.
                    imeAction = ImeAction.Done,
                    capitalization = KeyboardCapitalization.None,
                )
            }
            item {
                InlineTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = stringResource(R.string.password),
                    keyboardType = KeyboardType.Password,
                    imeAction = ImeAction.Done,
                    isPassword = true,
                    onImeDone = {
                        // Gate the keyboard's Done action the same way the
                        // Submit chip is gated. Otherwise Enter with an empty
                        // email fires the request anyway and Supabase returns
                        // `validation_failed: missing email or phone`.
                        if (email.isNotEmpty() && password.isNotEmpty()) {
                            onSubmit(email, password)
                        }
                    },
                )
            }

            if (authFault != null) {
                item {
                    Text(
                        stringResource(com.runapp.watchwear.authFaultMessage(authFault)),
                        style = MaterialTheme.typography.caption3,
                        color = DuskPalette.error,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 8.dp),
                    )
                }
            }

            item {
                Chip(
                    onClick = { onSubmit(email, password) },
                    enabled = !loading && email.isNotEmpty() && password.isNotEmpty(),
                    label = {
                        if (loading) {
                            CircularProgressIndicator(
                                strokeWidth = 2.dp,
                                modifier = Modifier.height(16.dp),
                            )
                        } else {
                            Text(stringResource(R.string.submit))
                        }
                    },
                    colors = ChipDefaults.primaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            item {
                Chip(
                    onClick = onCancel,
                    enabled = !loading,
                    label = { Text(stringResource(R.string.cancel)) },
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        PositionIndicator(scalingLazyListState = listState)
    }
}

@Composable
internal fun InlineTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    keyboardType: KeyboardType,
    imeAction: ImeAction,
    isPassword: Boolean = false,
    capitalization: KeyboardCapitalization = KeyboardCapitalization.Sentences,
    onImeDone: (() -> Unit)? = null,
) {
    val focusRequester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current

    // Internal TextFieldValue so we control the cursor position. After the
    // user commits (Done), we reset selection to position 0 — otherwise the
    // cursor stays at the end of a long string and `BasicTextField`
    // scrolls the viewport to the cursor, hiding the leading characters
    // (the bug where "runner@test.com" visually rendered as "test.com").
    var fieldState by remember(value.length == 0) {
        mutableStateOf(TextFieldValue(value, TextRange(value.length)))
    }
    // Keep internal state in sync when the parent rewrites the string
    // (e.g. the `.trim().lowercase()` transform on email).
    LaunchedEffect(value) {
        if (fieldState.text != value) {
            fieldState = fieldState.copy(text = value)
        }
    }

    val handleAction: () -> Unit = {
        fieldState = fieldState.copy(selection = TextRange.Zero)
        keyboard?.hide()
        focusManager.clearFocus()
        onImeDone?.invoke()
    }
    val handleValueChange: (TextFieldValue) -> Unit = { new ->
        val text = new.text
        if (text.any { it == '\n' || it == '\r' }) {
            val stripped = text.replace("\n", "").replace("\r", "")
            fieldState = new.copy(text = stripped)
            onValueChange(stripped)
            handleAction()
        } else {
            fieldState = new
            onValueChange(text)
        }
    }

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(DuskPalette.nightHigh)
            .clickable {
                focusRequester.requestFocus()
                keyboard?.show()
            }
            .padding(horizontal = 10.dp, vertical = 6.dp),
    ) {
        Column {
            Text(
                label,
                style = MaterialTheme.typography.caption3,
                color = DuskPalette.mistMuted,
            )
            Box {
                if (value.isEmpty()) {
                    Text(
                        stringResource(R.string.tap_here),
                        style = MaterialTheme.typography.body2,
                        color = DuskPalette.mistMuted,
                    )
                }
                BasicTextField(
                    value = fieldState,
                    onValueChange = handleValueChange,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = keyboardType,
                        imeAction = imeAction,
                        capitalization = capitalization,
                        autoCorrectEnabled = false,
                    ),
                    keyboardActions = KeyboardActions(
                        onDone = { handleAction() },
                        onGo = { handleAction() },
                        onSend = { handleAction() },
                        onSearch = { handleAction() },
                        onNext = {
                            // Email → Password focus jump. Password
                            // won't have a "Next" handler because its
                            // imeAction is Done, but wire for safety.
                            if (onImeDone == null) {
                                focusManager.moveFocus(FocusDirection.Next)
                            } else {
                                handleAction()
                            }
                        },
                    ),
                    visualTransformation = if (isPassword) {
                        PasswordVisualTransformation()
                    } else {
                        VisualTransformation.None
                    },
                    textStyle = TextStyle(
                        color = DuskPalette.mist,
                        fontSize = MaterialTheme.typography.body2.fontSize,
                    ),
                    cursorBrush = SolidColor(DuskPalette.mist),
                    modifier = Modifier
                        .fillMaxWidth()
                        .focusRequester(focusRequester),
                )
            }
        }
    }
}


@Composable
internal fun RunningScreen(
    elapsedMs: Long,
    distanceM: Double,
    paceSecPerKm: Double?,
    preferredUnit: com.runapp.watchwear.recording.DistanceUnit,
    bpm: Int?,
    hrAvailability: HeartRateAvailability,
    hrZoneCutoffs: List<Int>?,
    lapCount: Int,
    paused: Boolean,
    locationAvailable: Boolean,
    noGpsYet: Boolean,
    offRouteDistanceM: Double?,
    routeRemainingM: Double?,
    routeWaypoints: List<com.runapp.watchwear.recording.RouteMath.LatLng>,
    ambient: Boolean,
    /// Race mode for this run. While it is live (not ended), Stop pauses and
    /// the held button on the paused screen is "Finish race".
    raceRun: com.runapp.watchwear.RaceRunState?,
    /// Metres to the race's start line, until the start is timed (#1307).
    raceToStartM: Double?,
    /// The live step of today's workout; null on a free run.
    workoutView: com.runapp.watchwear.workout.WorkoutView?,
    /// "Timing started" / "Finished!" on a park course; null otherwise.
    courseCue: com.runapp.watchwear.CourseCueView?,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onLap: () -> Unit,
    onStop: () -> Unit,
    timeSource: TimeSource = TimeTextDefaults.timeSource(TimeTextDefaults.timeFormat()),
) {
    val haptics = androidx.compose.ui.platform.LocalHapticFeedback.current
    val raceLive = raceRun != null && (!raceRun.ended || raceRun.finishPending)

    // Off-route hysteresis: alert above 40 m, clear below 20 m. Single
    // haptic pulse when the state flips to "off" — drivers an alert
    // without the pulsing-every-tick spam a flat threshold would cause
    // at the boundary.
    var wasOffRoute by remember { mutableStateOf(false) }
    val currentlyOffRoute = offRouteDistanceM != null && offRouteDistanceM > 40
    val backOnRoute = offRouteDistanceM != null && offRouteDistanceM < 20
    LaunchedEffect(currentlyOffRoute, backOnRoute) {
        if (currentlyOffRoute && !wasOffRoute) {
            wasOffRoute = true
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
            delay(180)
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        } else if (backOnRoute && wasOffRoute) {
            wasOffRoute = false
        }
    }
    // Ambient mode: OEM burn-in protection rules apply — pure-black
    // background, thin outlined text, no solid fills, and the content
    // shifts a few dp each minute (handled by the system if we use the
    // `TimeText` primitive). The recording continues in the service;
    // this branch is purely lower-power rendering.
    if (ambient) {
        Scaffold(timeText = { TimeText() }) {
            Column(
                modifier = Modifier.fillMaxSize().padding(16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Text(
                    formatElapsed(elapsedMs),
                    style = MaterialTheme.typography.display1.copy(
                        fontWeight = androidx.compose.ui.text.font.FontWeight.Light,
                    ),
                    color = Color.White,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    distanceLabel(distanceM, preferredUnit),
                    style = MaterialTheme.typography.body1,
                    color = Color.White.copy(alpha = 0.72f),
                )
                if (courseCue != null) {
                    Spacer(Modifier.height(2.dp))
                    // Ambient: white outline-weight text, no fill.
                    Text(
                        courseCueText(courseCue),
                        style = MaterialTheme.typography.title3,
                        color = Color.White,
                    )
                }
                if (paused) {
                    Spacer(Modifier.height(2.dp))
                    Text(
                        stringResource(R.string.paused_lower),
                        style = MaterialTheme.typography.caption2,
                        color = Color.White.copy(alpha = 0.4f),
                    )
                }
            }
        }
        return
    }

    // Stats first, on a plain night face: no map sits behind the numbers, so
    // nothing crosses them. The stats stack is fitted to the round face above
    // one row of controls (`RoundFitColumn`), and a loaded route shows as a
    // ring around the bezel that fills as it is covered.
    val screenDp = LocalConfiguration.current.screenWidthDp.toFloat()
    val controls = roundControls(screenDp, count = 3)
    val routeTotalM = remember(routeWaypoints) {
        com.runapp.watchwear.recording.RouteMath.lengthM(routeWaypoints)
    }
    val routeCovered = com.runapp.watchwear.recording.RouteMath.coveredFraction(routeTotalM, routeRemainingM)

    Box(modifier = Modifier.fillMaxSize()) {
        if (routeCovered != null) RouteProgressRing(routeCovered)

        RoundFitColumn(bottom = controls.top - STATS_TO_CONTROLS_GAP, minTop = ROUND_SAFE_INSET) {
            StatLine(timeSource.currentTime, MaterialTheme.typography.caption2, DuskPalette.mistMuted)
            if (!locationAvailable) {
                StatLine(
                    if (noGpsYet) stringResource(R.string.no_gps_time_only) else stringResource(R.string.gps_lost),
                    MaterialTheme.typography.caption3,
                    DuskPalette.warning,
                )
            }
            if (wasOffRoute && offRouteDistanceM != null) {
                StatLine(
                    stringResource(R.string.off_route_distance, offRouteDistanceM.toInt()),
                    MaterialTheme.typography.caption3,
                    DuskPalette.warning,
                )
            }
            if (raceRun != null) {
                RaceCaption(raceRun = raceRun)
            }
            // Big and short: the moment the box is left or entered is the
            // one glance the runner gives the wrist.
            if (courseCue != null) {
                StatLine(
                    courseCueText(courseCue),
                    // The refusal is a sentence the runner must read whole,
                    // so it is set smaller and allowed to wrap.
                    if (courseCue.refused) MaterialTheme.typography.caption1 else MaterialTheme.typography.title3,
                    MaterialTheme.colors.primary,
                    maxLines = if (courseCue.refused) 4 else 1,
                )
            }
            // How far the start line is, until the start is timed: before the
            // race binds as well as after, so the runner on the line before GO
            // can see it (#1307).
            if (raceToStartM != null && raceRun?.undoOpen != true) {
                StatLine(
                    stringResource(R.string.race_to_start_line, distanceLabel(raceToStartM, preferredUnit)),
                    MaterialTheme.typography.caption3,
                    DuskPalette.lilac,
                )
            }
            StatLine(
                formatElapsed(elapsedMs),
                RunTimeStyle,
                if (paused) DuskPalette.mistMuted else DuskPalette.mist,
            )
            StatLine(distanceLabel(distanceM, preferredUnit), RunDistanceStyle, DuskPalette.mist)
            // Pace on the left; on the right what is left of the thing being
            // followed: the workout step when one is live, else the route.
            val pace = when {
                paused -> stringResource(R.string.paused_lower)
                paceSecPerKm != null && paceSecPerKm > 0 -> paceLabel(paceSecPerKm, preferredUnit)
                else -> null
            }
            val toGo = when {
                workoutView != null -> workoutStepLine(workoutView, preferredUnit)
                routeRemainingM != null && routeRemainingM > 1.0 -> distanceToGoLabel(routeRemainingM, preferredUnit)
                else -> null
            }
            if (pace != null || toGo != null) {
                Row(
                    modifier = Modifier.testTag(RUN_STAT_TAG),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (pace != null) {
                        Text(
                            pace,
                            style = MaterialTheme.typography.body2,
                            color = if (paused) DuskPalette.mistMuted else DuskPalette.mist,
                            maxLines = 1,
                        )
                    }
                    if (toGo != null) {
                        Text(toGo, style = MaterialTheme.typography.body2, color = DuskPalette.lilac, maxLines = 1)
                    }
                }
            }
            // The heart-rate slot reports its own absence rather than
            // collapsing: a blank space read the same for a declined
            // permission, a watch with no sensor, a refused registration
            // and a sample that simply had not landed yet (decisions § 1052).
            val hrLabel = when (heartRateCaption(hrAvailability, bpm)) {
                // Falls back to bare "146 bpm" when the cutoffs haven't been
                // resolved (no hr_zones / max_hr_bpm / DOB set, or the
                // session-restore prefs fetch hasn't returned yet).
                HeartRateCaptionKind.Reading -> bpm?.let { b ->
                    val z = hrZoneOf(b, hrZoneCutoffs)
                    if (z != null) stringResource(R.string.bpm_zone, b, z) else stringResource(R.string.bpm, b)
                }
                HeartRateCaptionKind.Acquiring -> stringResource(R.string.hr_acquiring)
                HeartRateCaptionKind.OffWrist -> stringResource(R.string.hr_off_wrist)
                HeartRateCaptionKind.Unavailable -> stringResource(R.string.hr_none)
                HeartRateCaptionKind.None -> null
            }
            val secondary = listOfNotNull(
                hrLabel,
                lapCount.takeIf { it > 0 }?.let { stringResource(R.string.lap_number, it) },
            )
            if (secondary.isNotEmpty()) {
                StatLine(secondary.joinToString(" · "), MaterialTheme.typography.caption1, DuskPalette.mistMuted)
            }
        }

        // audit/accessibility (May 2026) High — every running-screen Button
        // declares a contentDescription and role so TalkBack announces a
        // useful label instead of the visual content ("||", "Go", "Lap").
        // Inside "Not finished? Resume" the resume control IS the undo, so
        // it says so to TalkBack as well as on the caption above.
        val resumeCd = if (raceRun?.undoOpen == true) {
            stringResource(R.string.race_undo_resume)
        } else {
            stringResource(R.string.cd_resume_run)
        }
        val pauseCd = stringResource(R.string.cd_pause_run)
        val lapCd = if (workoutView?.step != null) {
            stringResource(R.string.cd_mark_lap_skip_step)
        } else {
            stringResource(R.string.cd_mark_lap)
        }
        val quiet = ButtonDefaults.secondaryButtonColors(
            backgroundColor = DuskPalette.nightHigh,
            contentColor = DuskPalette.mist,
        )
        // One row of three equal buttons, as low as the bezel's curve lets
        // the outer two go (`roundControls`), always on the face: with no map
        // to uncover there is nothing to hide them for.
        Row(
            modifier = Modifier.align(Alignment.TopCenter).offset(y = controls.top),
            horizontalArrangement = Arrangement.spacedBy(controls.gap),
        ) {
            if (paused) {
                Button(
                    onClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        onResume()
                    },
                    modifier = Modifier
                        .size(controls.diameter)
                        .testTag(RUN_CONTROL_TAG)
                        .semantics {
                            contentDescription = resumeCd
                            role = Role.Button
                        },
                ) {
                    ControlLabel(stringResource(R.string.resume_short), controls.diameter)
                }
            } else {
                Button(
                    onClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        onPause()
                    },
                    modifier = Modifier
                        .size(controls.diameter)
                        .testTag(RUN_CONTROL_TAG)
                        .semantics {
                            contentDescription = pauseCd
                            role = Role.Button
                        },
                    colors = quiet,
                ) {
                    Text("||")
                }
            }
            Button(
                onClick = {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLap()
                },
                modifier = Modifier
                    .size(controls.diameter)
                    .testTag(RUN_CONTROL_TAG)
                    .semantics {
                        contentDescription = lapCd
                        role = Role.Button
                    },
                colors = quiet,
            ) {
                ControlLabel(stringResource(R.string.lap), controls.diameter)
            }
            HoldToStopButton(
                onStop = onStop,
                label = if (raceLive && paused) {
                    stringResource(R.string.race_finish_short)
                } else {
                    stringResource(R.string.stop)
                },
                contentDescription = if (raceLive && paused) {
                    stringResource(R.string.cd_finish_race)
                } else {
                    null
                },
                size = controls.diameter,
                modifier = Modifier.testTag(RUN_CONTROL_TAG),
            )
        }
    }
}

/// One line of the running or summary face's stats stack, tagged so the
/// round-fit test can find every line and check it against the bezel and the
/// controls.
@Composable
private fun StatLine(
    text: String,
    style: TextStyle,
    color: Color,
    maxLines: Int = 1,
) {
    Text(
        text,
        style = style,
        color = color,
        maxLines = maxLines,
        textAlign = TextAlign.Center,
        modifier = Modifier.testTag(RUN_STAT_TAG).then(if (maxLines > 1) Modifier.roundFitWrap() else Modifier),
    )
}

/// A round button's word. "Lap" and "Stop" fit a 44 dp circle; "Siguiente"
/// and "Concluído" do not, so a word wider than its button is drawn smaller
/// instead of being cut off at the edge.
@Composable
private fun ControlLabel(
    text: String,
    diameter: androidx.compose.ui.unit.Dp,
    modifier: Modifier = Modifier,
    color: Color = Color.Unspecified,
) {
    androidx.compose.ui.layout.Layout(
        content = {
            Text(text, style = MaterialTheme.typography.caption2, color = color, maxLines = 1, softWrap = false)
        },
        modifier = modifier.testTag(RUN_CONTROL_LABEL_TAG),
    ) { measurables, _ ->
        val word = measurables.first().measure(androidx.compose.ui.unit.Constraints())
        val room = (diameter.toPx() * CONTROL_LABEL_FRACTION)
        val scale = minOf(1f, room / word.width.coerceAtLeast(1))
        layout((word.width * scale).toInt(), (word.height * scale).toInt()) {
            word.placeWithLayer(0, 0) {
                scaleX = scale
                scaleY = scale
                transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 0f)
            }
        }
    }
}

/// The share of a round button's width its word may take: the chord a line
/// of text has across the circle, less a little air.
private const val CONTROL_LABEL_FRACTION = 0.76f

internal const val RUN_CONTROL_LABEL_TAG = "run-control-label"
internal const val RUN_STAT_TAG = "run-stat"
internal const val RUN_CONTROL_TAG = "run-control"
internal const val ROUTE_RING_TAG = "route-ring"

/// Clear space between the last stat line and the controls under it.
private val STATS_TO_CONTROLS_GAP = 2.dp

/// The elapsed time: the one number read at a glance mid-stride, so it is the
/// largest thing on the face. Digits have no descenders, so the line is
/// trimmed to the type size instead of carrying the font's full line gap.
private val RunTimeStyle: TextStyle
    @Composable get() = MaterialTheme.typography.display1.copy(
        fontSize = 46.sp,
        lineHeight = 48.sp,
        fontWeight = androidx.compose.ui.text.font.FontWeight.Normal,
        platformStyle = androidx.compose.ui.text.PlatformTextStyle(includeFontPadding = false),
        lineHeightStyle = FixedLine,
    )

private val RunDistanceStyle: TextStyle
    @Composable get() = MaterialTheme.typography.title2.copy(
        fontSize = 22.sp,
        lineHeight = 26.sp,
        platformStyle = androidx.compose.ui.text.PlatformTextStyle(includeFontPadding = false),
        lineHeightStyle = FixedLine,
    )

private val FixedLine = androidx.compose.ui.text.style.LineHeightStyle(
    alignment = androidx.compose.ui.text.style.LineHeightStyle.Alignment.Center,
    trim = androidx.compose.ui.text.style.LineHeightStyle.Trim.None,
)

/// Route progress as a thin ring just inside the bezel: a dim full circle,
/// filled in coral clockwise from the top as the route is covered.
@Composable
private fun RouteProgressRing(fraction: Float) {
    val track = DuskPalette.nightHigh
    val fill = DuskPalette.coral
    androidx.compose.foundation.Canvas(modifier = Modifier.fillMaxSize().testTag(ROUTE_RING_TAG)) {
        val stroke = ROUTE_RING_STROKE.toPx()
        val diameter = size.minDimension - 2 * (ROUTE_RING_INSET.toPx() + stroke / 2)
        val topLeft = Offset((size.width - diameter) / 2, (size.height - diameter) / 2)
        val arc = androidx.compose.ui.geometry.Size(diameter, diameter)
        drawArc(
            color = track,
            startAngle = 0f,
            sweepAngle = 360f,
            useCenter = false,
            topLeft = topLeft,
            size = arc,
            style = androidx.compose.ui.graphics.drawscope.Stroke(stroke),
        )
        if (fraction > 0f) {
            drawArc(
                color = fill,
                startAngle = -90f,
                sweepAngle = 360f * fraction,
                useCenter = false,
                topLeft = topLeft,
                size = arc,
                style = androidx.compose.ui.graphics.drawscope.Stroke(
                    stroke,
                    cap = androidx.compose.ui.graphics.StrokeCap.Round,
                ),
            )
        }
    }
}

private val ROUTE_RING_STROKE = 3.dp
private val ROUTE_RING_INSET = 2.dp

/// Pre-run route picker. Compact list of the user's saved routes; tap
/// to select, "None" to clear the current selection, "Cancel" to back
/// out without changing it. Refreshing the list happens in the
/// ViewModel (`refreshRoutes`) when the stage flips to RoutePicker —
/// the UI here only renders what's in `state.routes`.
@Composable
private fun RoutePickerScreen(
    routes: List<com.runapp.watchwear.SavedRoute>,
    selectedId: String?,
    loading: Boolean,
    unavailable: Boolean,
    preferredUnit: com.runapp.watchwear.recording.DistanceUnit,
    onPick: (com.runapp.watchwear.SavedRoute) -> Unit,
    onClear: () -> Unit,
    onCancel: () -> Unit,
) {
    val listState = rememberScalingLazyListState()
    // Rotary bezel / crown scroll for the route list. Persona samsung #32.
    val rotaryFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { rotaryFocus.requestFocus() }
    Box(modifier = Modifier.fillMaxSize()) {
        ScalingLazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .rotaryScrollable(
                    RotaryScrollableDefaults.behavior(scrollableState = listState),
                    focusRequester = rotaryFocus,
                ),
            state = listState,
            horizontalAlignment = Alignment.CenterHorizontally,
            autoCentering = AutoCenteringParams(itemIndex = 0),
            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 24.dp),
        ) {
            item {
                Text(
                    stringResource(R.string.route),
                    style = MaterialTheme.typography.title3,
                )
            }
            if (loading && routes.isEmpty()) {
                item {
                    CircularProgressIndicator(
                        strokeWidth = 2.dp,
                        modifier = Modifier.height(16.dp),
                    )
                }
            }
            item {
                Chip(
                    onClick = onClear,
                    label = {
                        Text(
                            stringResource(R.string.route_none),
                            style = MaterialTheme.typography.caption2,
                        )
                    },
                    colors = if (selectedId == null)
                        ChipDefaults.primaryChipColors()
                    else ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            items(routes.size) { i ->
                val r = routes[i]
                val isSelected = r.id == selectedId
                Chip(
                    onClick = { onPick(r) },
                    label = {
                        Column {
                            Text(
                                r.name,
                                style = MaterialTheme.typography.caption2,
                                maxLines = 1,
                            )
                            Text(
                                if (r.courseId != null) {
                                    stringResource(R.string.route_course_caption, distanceLabel(r.distanceM, preferredUnit))
                                } else {
                                    distanceLabel(r.distanceM, preferredUnit)
                                },
                                style = MaterialTheme.typography.caption3,
                                color = DuskPalette.mistMuted,
                            )
                        }
                    },
                    colors = if (isSelected)
                        ChipDefaults.primaryChipColors()
                    else ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (routes.isEmpty() && !loading) {
                item {
                    Text(
                        // An empty list has two causes and they need different
                        // sentences. "Build a route on the phone or web first"
                        // is advice for a runner who has none; it is wrong, and
                        // unactionable, for one whose watch simply could not
                        // reach the list.
                        stringResource(
                            if (unavailable) {
                                R.string.route_picker_unavailable
                            } else {
                                R.string.route_picker_empty
                            }
                        ),
                        style = MaterialTheme.typography.caption3,
                        color = DuskPalette.mistMuted,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
                    )
                }
            }
            item {
                Chip(
                    onClick = onCancel,
                    label = { Text(stringResource(R.string.cancel)) },
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        PositionIndicator(scalingLazyListState = listState)
    }
}

@Composable
private fun courseCueText(cue: com.runapp.watchwear.CourseCueView): String {
    val context = androidx.compose.ui.platform.LocalContext.current
    return com.runapp.watchwear.courseCueLabel(cue) { id, args -> context.getString(id, *args) }
}

/// The race line on the running screen: the gun clock while the race is
/// live, ticking from the device clock against the offset-corrected gun so it
/// keeps counting through a pause; "Race ended" once the host has ended it.
/// A late start stays on the screen for the rest of the race rather than
/// flashing past as the phone's banner does: a glance can land at any time.
@Composable
private fun RaceCaption(raceRun: com.runapp.watchwear.RaceRunState) {
    // A line finish filed and the run held: say so, and that the resume
    // button takes it back for the next minute (#1307 m11).
    if (raceRun.undoOpen) {
        StatLine(
            stringResource(R.string.race_finish_recorded),
            MaterialTheme.typography.caption3,
            MaterialTheme.colors.primary,
        )
        StatLine(
            stringResource(R.string.race_undo_resume),
            MaterialTheme.typography.caption3,
            DuskPalette.warning,
        )
        return
    }
    if (raceRun.ended) {
        StatLine(
            stringResource(R.string.race_ended),
            MaterialTheme.typography.caption3,
            DuskPalette.warning,
        )
        return
    }
    if (raceRun.lateStart) {
        StatLine(
            stringResource(R.string.race_late_start),
            MaterialTheme.typography.caption3,
            DuskPalette.warning,
        )
    }
    val gun = raceRun.gunStartDeviceMs ?: return
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(gun) {
        while (true) {
            now = System.currentTimeMillis()
            delay(1_000)
        }
    }
    StatLine(
        stringResource(R.string.race_clock, formatElapsed((now - gun).coerceAtLeast(0L))),
        MaterialTheme.typography.caption3,
        MaterialTheme.colors.primary,
    )
}

/// Stop button that requires an ~800 ms press before firing `onStop`.
/// A circular progress ring fills around the button during the hold;
/// releasing early cancels. Prevents a single accidental tap from ending
/// a long run — the single most damaging mis-tap a runner can make.
@Composable
private fun HoldToStopButton(
    onStop: () -> Unit,
    label: String,
    contentDescription: String?,
    size: androidx.compose.ui.unit.Dp,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    var progress by remember { mutableFloatStateOf(0f) }
    var holdJob by remember { mutableStateOf<Job?>(null) }
    val holdDurationMs = 800L

    Box(
        modifier = modifier
            .size(size)
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    holdJob?.cancel()
                    holdJob = scope.launch {
                        val startMs = System.currentTimeMillis()
                        while (isActive) {
                            val elapsed = System.currentTimeMillis() - startMs
                            progress = (elapsed.toFloat() / holdDurationMs)
                                .coerceAtMost(1f)
                            if (elapsed >= holdDurationMs) {
                                onStop()
                                progress = 0f
                                break
                            }
                            delay(16)
                        }
                    }
                    waitForUpOrCancellation()
                    holdJob?.cancel()
                    holdJob = null
                    progress = 0f
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        // Ring fills from 0 → 1 during the hold. Only drawn while held so
        // it doesn't compete visually with the Pause / Lap buttons when
        // the runner is just looking at their stats.
        if (progress > 0f) {
            CircularProgressIndicator(
                progress = progress,
                modifier = Modifier.size(size),
                strokeWidth = 3.dp,
                indicatorColor = MaterialTheme.colors.onPrimary,
                trackColor = Color.Transparent,
            )
        }
        Box(
            modifier = Modifier
                .size(size - 6.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colors.primary),
            contentAlignment = Alignment.Center,
        ) {
            ControlLabel(
                label,
                size - 6.dp,
                color = MaterialTheme.colors.onPrimary,
                modifier = if (contentDescription != null) {
                    Modifier.semantics { this.contentDescription = contentDescription }
                } else {
                    Modifier
                },
            )
        }
    }
}

@Composable
internal fun PostRunScreen(
    summary: com.runapp.watchwear.FinishedSummary?,
    bodyWeightKg: Double?,
    showCalories: Boolean,
    preferredUnit: com.runapp.watchwear.recording.DistanceUnit,
    synced: Boolean,
    syncing: Boolean,
    syncFault: com.runapp.watchwear.SyncFault?,
    authed: Boolean,
    onSync: () -> Unit,
    onSignIn: () -> Unit,
    onStartNext: () -> Unit,
    onDiscard: () -> Unit,
    /// The park course's cue at the Stop: a finished course shows the time
    /// the board will keep.
    courseCue: com.runapp.watchwear.CourseCueView? = null,
    timeSource: TimeSource = TimeTextDefaults.timeSource(TimeTextDefaults.timeFormat()),
) {
    // The same face as the running screen: a stats stack fitted to the round
    // display above one row of controls. No route outline: with six figures
    // on the face there is nowhere it would not cross one, and the phone and
    // web run pages draw it far better. Splits are left to those pages too.
    val screenDp = LocalConfiguration.current.screenWidthDp.toFloat()
    val controls = roundControls(screenDp, count = if (synced || summary == null) 1 else 3)

    Box(modifier = Modifier.fillMaxSize()) {
        // Discard on this screen ends an UNSYNCED run: `RunViewModel.discard`
        // drops the queue entry and the track file it points at (§ 1388), and
        // while the run has not reached Supabase those two are the only place
        // it exists. So it is behind the estate's two-press confirm (decisions
        // § 1206) like the crash-recovery prompt's Discard and both watchOS
        // ones (§ 1208), not a single tap. The arm cannot be announced on the
        // control itself (a round `×` has no room for a word, and a recolour
        // would make the arm a colour), so the armed state swaps the row for a
        // labelled chip under the stake.
        var discardArmedAtMs by remember { mutableStateOf<Long?>(null) }
        LaunchedEffect(discardArmedAtMs) {
            val armedAt = discardArmedAtMs ?: return@LaunchedEffect
            delay(CONFIRM_WINDOW_MS)
            if (discardArmedAtMs == armedAt) discardArmedAtMs = null
        }
        val onDiscardPress: () -> Unit = {
            val now = System.currentTimeMillis()
            when (confirmPress(discardArmedAtMs, now)) {
                ConfirmPress.Armed -> discardArmedAtMs = now
                ConfirmPress.Confirmed -> {
                    discardArmedAtMs = null
                    onDiscard()
                }
            }
        }
        // A sync that lands while the guard is armed retires the confirm rather
        // than leaving it live over a run that is no longer only here.
        val discardArmed = discardArmedAtMs != null && !synced && summary != null

        // The two states in which the primary action cannot be Sync, because
        // a drain cannot get through without a session and this screen
        // carried no way to get one (decisions § 1545). `!authed` is the same
        // dead affordance one step earlier: a run recorded signed-out queues
        // locally and `drainQueue` returns before reading anything without a
        // session. One control covers both, the remedy being identical.
        val needsSignIn = !synced && (!authed || syncFault == com.runapp.watchwear.SyncFault.SignInRequired)

        RoundFitColumn(bottom = controls.top - STATS_TO_CONTROLS_GAP, minTop = ROUND_SAFE_INSET) {
            StatLine(timeSource.currentTime, MaterialTheme.typography.caption2, DuskPalette.mistMuted)
            if (summary != null) {
                StatLine(distanceLabel(summary.distanceM, preferredUnit), SummaryDistanceStyle, DuskPalette.mist)
                val avgPace = if (summary.distanceM >= 1.0 && summary.durationS > 0) {
                    paceLabel(summary.durationS / (summary.distanceM / 1000.0), preferredUnit)
                } else {
                    null
                }
                StatLine(
                    listOfNotNull(formatDuration(summary.durationS), avgPace).joinToString(" · "),
                    MaterialTheme.typography.body2,
                    DuskPalette.mist,
                )
                // Calorie estimate (persona samsung #34). Same 1 kcal/kg/km
                // ladder the phone/web run-detail uses, so the figure here
                // matches what the synced run shows there (modulo the gender
                // calibration the watch deliberately can't read — see
                // RunCalories). Gated on the universal `show_calories`
                // opt-out, and labelled "(est)" when no body weight is set so
                // the 70 kg fallback never reads as a measured figure.
                val kcal = if (showCalories) {
                    com.runapp.watchwear.recording.RunCalories.estimate(
                        summary.distanceM, bodyWeightKg, summary.activityType,
                    ).takeIf { it > 0 }
                } else {
                    null
                }
                val body = listOfNotNull(
                    summary.avgBpm?.let { stringResource(R.string.bpm_avg, it.toInt()) },
                    kcal?.let { stringResource(if (bodyWeightKg != null) R.string.kcal else R.string.kcal_est, it) },
                )
                if (body.isNotEmpty()) {
                    StatLine(body.joinToString(" · "), MaterialTheme.typography.caption1, DuskPalette.mistMuted)
                }
                summary.steps?.takeIf { it > 0 }?.let { steps ->
                    StatLine(
                        pluralStringResource(R.plurals.steps, steps, steps),
                        MaterialTheme.typography.caption1,
                        DuskPalette.mistMuted,
                    )
                }
                summary.race?.let { race ->
                    StatLine(
                        if (race.finished) {
                            stringResource(R.string.race_result_finished, formatDuration(race.durationS))
                        } else {
                            stringResource(R.string.race_result_dnf)
                        },
                        MaterialTheme.typography.caption2,
                        MaterialTheme.colors.primary,
                    )
                }
                if (courseCue?.closed == true) {
                    StatLine(courseCueText(courseCue), MaterialTheme.typography.caption2, MaterialTheme.colors.primary)
                }
                if (discardArmed) {
                    StatLine(
                        pluralStringResource(R.plurals.discard_stake, 1),
                        MaterialTheme.typography.caption2,
                        DuskPalette.warning,
                        maxLines = 2,
                    )
                } else if (synced) {
                    StatLine(stringResource(R.string.synced), MaterialTheme.typography.caption2, DuskPalette.success)
                } else if (syncFault != null) {
                    StatLine(
                        stringResource(com.runapp.watchwear.syncFaultMessage(syncFault)),
                        MaterialTheme.typography.caption2,
                        DuskPalette.error,
                        maxLines = 2,
                    )
                } else if (needsSignIn && !syncing) {
                    // The primary button is the account mark here, so the
                    // line above it has to say what it does.
                    StatLine(
                        stringResource(R.string.sync_fault_sign_in),
                        MaterialTheme.typography.caption2,
                        DuskPalette.warning,
                        maxLines = 2,
                    )
                } else {
                    StatLine(
                        stringResource(if (syncing) R.string.syncing else R.string.not_synced),
                        MaterialTheme.typography.caption2,
                        DuskPalette.mistMuted,
                    )
                }
            }
        }

        val quiet = ButtonDefaults.secondaryButtonColors(
            backgroundColor = DuskPalette.nightHigh,
            contentColor = DuskPalette.mist,
        )
        if (discardArmed) {
            // The armed state replaces the whole control row with one labelled
            // chip, and the stake takes the sync line above it. That also
            // moves the commit target away from where the arming tap landed:
            // a double tap on the end button reaches empty space, not the
            // confirm.
            val confirmCd = stringResource(R.string.cd_discard_confirm)
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .offset(y = controls.top)
                    .height(controls.diameter),
                contentAlignment = Alignment.Center,
            ) {
                Chip(
                    onClick = onDiscardPress,
                    label = {
                        Text(
                            stringResource(R.string.discard_confirm),
                            style = MaterialTheme.typography.caption1,
                            maxLines = 1,
                        )
                    },
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier
                        .height(controls.diameter)
                        .widthIn(max = (screenDp * ARMED_CHIP_FRACTION).dp)
                        .testTag(RUN_CONTROL_TAG)
                        .semantics {
                            contentDescription = confirmCd
                            role = Role.Button
                        },
                )
            }
        } else {
            // audit/accessibility (May 2026) High — "Sync" / "Done" / "Next" /
            // "×" announce as their visual content otherwise; the
            // contentDescription names each action explicitly.
            val primaryCd = when {
                syncing -> stringResource(R.string.cd_syncing_run)
                synced -> stringResource(R.string.cd_start_next_run)
                needsSignIn -> stringResource(R.string.cd_sign_in)
                else -> stringResource(R.string.cd_sync_run)
            }
            Row(
                modifier = Modifier.align(Alignment.TopCenter).offset(y = controls.top),
                horizontalArrangement = Arrangement.spacedBy(controls.gap),
            ) {
                // "Start next run" — only meaningful while the current run is
                // not yet synced (post-sync the one button already does it).
                if (!synced && summary != null) {
                    val nextCd = stringResource(R.string.cd_start_next_run)
                    Button(
                        onClick = onStartNext,
                        modifier = Modifier
                            .size(controls.diameter)
                            .testTag(RUN_CONTROL_TAG)
                            .semantics {
                                contentDescription = nextCd
                                role = Role.Button
                            },
                        colors = quiet,
                    ) {
                        ControlLabel(stringResource(R.string.next), controls.diameter)
                    }
                }
                // The primary action: Sync until the run lands, Done after.
                // Signed out it is Sign in, as the account mark: "Se
                // connecter" and "Iniciar sesión" do not fit a round button
                // where "Sync" and "Done" do, and the line above says the
                // words ("Sign in again to sync").
                Button(
                    onClick = when {
                        synced -> onStartNext
                        needsSignIn -> onSignIn
                        else -> onSync
                    },
                    enabled = !syncing,
                    modifier = Modifier
                        .size(controls.diameter)
                        .testTag(RUN_CONTROL_TAG)
                        .semantics {
                            contentDescription = primaryCd
                            role = Role.Button
                        },
                ) {
                    when {
                        syncing -> CircularProgressIndicator(
                            strokeWidth = 2.dp,
                            modifier = Modifier.size(16.dp),
                        )
                        synced -> ControlLabel(stringResource(R.string.done), controls.diameter)
                        needsSignIn -> Icon(
                            imageVector = Icons.Filled.AccountCircle,
                            contentDescription = null,
                            modifier = Modifier.size(ButtonDefaults.SmallIconSize),
                        )
                        else -> ControlLabel(stringResource(R.string.sync), controls.diameter)
                    }
                }
                // Discard: the destructive action at the end of the row, where
                // Stop sits on the running screen. One tap ARMS; the confirm
                // that commits renders in place of this whole row.
                if (!synced && summary != null) {
                    val discardCd = stringResource(R.string.cd_discard_unsaved_run)
                    Button(
                        onClick = onDiscardPress,
                        modifier = Modifier
                            .size(controls.diameter)
                            .testTag(RUN_CONTROL_TAG)
                            .semantics {
                                contentDescription = discardCd
                                role = Role.Button
                            },
                        colors = quiet,
                    ) {
                        Text(
                            stringResource(R.string.discard_short),
                            style = MaterialTheme.typography.body2,
                        )
                    }
                }
            }
        }
    }
}

/// The widest the armed-discard chip may be: its rounded ends stay inside
/// the bezel at the height of the control row on a 192 dp face.
private const val ARMED_CHIP_FRACTION = 0.6f

private val SummaryDistanceStyle: TextStyle
    @Composable get() = MaterialTheme.typography.display3.copy(
        fontSize = 30.sp,
        lineHeight = 34.sp,
        platformStyle = androidx.compose.ui.text.PlatformTextStyle(includeFontPadding = false),
        lineHeightStyle = FixedLine,
    )

/// The pre-run chip's summary of today's workout: its step count and what it
/// covers, distance and time both when it mixes the two axes.
@Composable
private fun workoutSummaryLabel(
    workout: com.runapp.watchwear.workout.PushedWorkout,
    unit: com.runapp.watchwear.recording.DistanceUnit,
): String = listOfNotNull(
    pluralStringResource(R.plurals.workout_step_count, workout.steps.size, workout.steps.size),
    workout.totalDistanceM?.let { distanceLabel(it.toDouble(), unit) },
    workout.totalDurationS?.let { formatDuration(it) },
).joinToString(" · ")

/// The running screen's step line: what the step is, and what is left of it
/// on its own axis.
@Composable
private fun workoutStepLine(
    view: com.runapp.watchwear.workout.WorkoutView,
    unit: com.runapp.watchwear.recording.DistanceUnit,
): String {
    val step = view.step ?: return stringResource(R.string.workout_done)
    val kind = stringResource(
        when (step.kind) {
            com.runapp.watchwear.workout.StepKind.Warmup -> R.string.workout_step_warmup
            com.runapp.watchwear.workout.StepKind.Rep -> R.string.workout_step_rep
            com.runapp.watchwear.workout.StepKind.Recovery -> R.string.workout_step_recovery
            com.runapp.watchwear.workout.StepKind.Walk -> R.string.workout_step_walk
            com.runapp.watchwear.workout.StepKind.Steady -> R.string.workout_step_steady
            com.runapp.watchwear.workout.StepKind.Cooldown -> R.string.workout_step_cooldown
        },
    )
    val name = if (step.repIndex != null && step.repTotal != null) {
        "$kind ${step.repIndex}/${step.repTotal}"
    } else {
        kind
    }
    val left = view.remainingS?.let { formatDuration(it) }
        ?: view.remainingM?.let { distanceLabel(it, unit) }
    return listOfNotNull(name, left).joinToString(" · ")
}

private fun formatDuration(totalS: Int): String {
    val h = totalS / 3600
    val m = (totalS % 3600) / 60
    val s = totalS % 60
    return if (h > 0) String.format(java.util.Locale.ROOT, "%d:%02d:%02d", h, m, s)
    else String.format(java.util.Locale.ROOT, "%d:%02d", m, s)
}

private fun formatElapsed(ms: Long): String {
    val total = ms / 1000
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) String.format(java.util.Locale.ROOT, "%d:%02d:%02d", h, m, s)
    else String.format(java.util.Locale.ROOT, "%02d:%02d", m, s)
}

private fun formatPace(secPerKm: Double): String {
    val m = (secPerKm / 60).toInt()
    val s = (secPerKm % 60).toInt()
    return String.format(java.util.Locale.ROOT, "%d:%02d", m, s)
}

/// Localized distance readout in the runner's [unit] (e.g. "5.12 km" /
/// "3.18 mi"). The number is formatted locale-aware; the unit word comes
/// from the unit-keyed string resource.
@Composable
private fun distanceLabel(
    distanceM: Double,
    unit: com.runapp.watchwear.recording.DistanceUnit,
): String {
    val num = com.runapp.watchwear.recording.formatDistance(distanceM, unit)
    val res = when (unit) {
        com.runapp.watchwear.recording.DistanceUnit.KM -> R.string.distance_km
        com.runapp.watchwear.recording.DistanceUnit.MI -> R.string.distance_mi
    }
    return stringResource(res, num)
}

/// Localized "X.XX km/mi recorded" for the crash-recovery prompt, in the
/// runner's [unit]. The prompt is how a runner decides whether the surviving
/// checkpoint is the run they care about, so a figure in the unit they do not
/// think in is the one place a wrong unit costs something.
@Composable
private fun distanceRecordedLabel(
    distanceM: Double,
    unit: com.runapp.watchwear.recording.DistanceUnit,
): String {
    val num = com.runapp.watchwear.recording.formatDistance(distanceM, unit)
    val res = when (unit) {
        com.runapp.watchwear.recording.DistanceUnit.KM -> R.string.distance_km_recorded
        com.runapp.watchwear.recording.DistanceUnit.MI -> R.string.distance_mi_recorded
    }
    return stringResource(res, num)
}

/// Localized "X.XX km/mi to go" route-remaining badge in the runner's [unit].
@Composable
private fun distanceToGoLabel(
    distanceM: Double,
    unit: com.runapp.watchwear.recording.DistanceUnit,
): String {
    val num = com.runapp.watchwear.recording.formatDistance(distanceM, unit)
    val res = when (unit) {
        com.runapp.watchwear.recording.DistanceUnit.KM -> R.string.distance_km_to_go
        com.runapp.watchwear.recording.DistanceUnit.MI -> R.string.distance_mi_to_go
    }
    return stringResource(res, num)
}

/// Localized pace readout in the runner's [unit] ("5:30 /km" / "8:51 /mi").
/// [paceSecPerKm] is converted to seconds-per-mile when the unit is miles.
@Composable
private fun paceLabel(
    paceSecPerKm: Double,
    unit: com.runapp.watchwear.recording.DistanceUnit,
): String {
    val perUnit = com.runapp.watchwear.recording.paceSecPerUnit(paceSecPerKm, unit)
    val res = when (unit) {
        com.runapp.watchwear.recording.DistanceUnit.KM -> R.string.pace_per_km
        com.runapp.watchwear.recording.DistanceUnit.MI -> R.string.pace_per_mi
    }
    return stringResource(res, formatPace(perUnit))
}

/// Resolve a localized label for an activity type. Covers every value the
/// `runs_activity_type_check` constraint admits, not only the four the chip
/// cycles: `default_activity_type` primes this from the phone's settings bag
/// unfiltered, so `stroller` reaches the wrist without ever being cycled to.
///
/// An unrecognised value is returned VERBATIM rather than capitalized. It can
/// only appear when this watch is older than the database, and a capitalized
/// token ("Stroller") is indistinguishable from a real translation — it hides
/// the drift on exactly the surface where it would be noticed. Web's
/// `activity_type.svelte.ts` refuses for the same reason.
@Composable
private fun activityLabel(activityType: String): String = when (activityType) {
    "run" -> stringResource(R.string.activity_run)
    "walk" -> stringResource(R.string.activity_walk)
    "hike" -> stringResource(R.string.activity_hike)
    "cycle" -> stringResource(R.string.activity_cycle)
    "stroller" -> stringResource(R.string.activity_stroller)
    else -> activityType
}
