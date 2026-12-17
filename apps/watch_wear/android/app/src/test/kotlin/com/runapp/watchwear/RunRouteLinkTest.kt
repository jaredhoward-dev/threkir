package com.runapp.watchwear

import com.runapp.watchwear.generated.RunRow
import com.runapp.watchwear.recording.Checkpoint
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// A run followed on the watch is linked to its route (issue #1636): the id
/// travels start intent -> service -> checkpoint -> queue -> `runs.route_id`,
/// and a link the server refuses is dropped, never the run.
class RunRouteLinkTest {

    private val routeId = "3f2b8c1e-5a47-4d0b-9c36-1e7a2b9d4f10"
    private val point = SavedRoute.Waypoint(52.5, 13.4)

    @Test
    fun `a saved route links its run and a park course does not`() {
        val saved = SavedRoute(routeId, "River loop", 5_000.0, listOf(point, point))
        assertEquals(routeId, saved.runRouteId)
        val course = SavedRoute(ParkCourse.ROUTE_ID_PREFIX + routeId, "Park 5K", 5_000.0, listOf(point, point), courseId = routeId)
        assertNull("a course id is not a routes row", course.runRouteId)
        assertNull("a course row must not link even with a uuid id", saved.copy(courseId = "c").runRouteId)
    }

    @Test
    fun `an id the column would refuse is never sent`() {
        for (bad in listOf("", "1765880000000", "park_course:x", "$routeId ", "not-a-uuid")) {
            assertNull(bad, SavedRoute(bad, "x", 1.0, listOf(point, point)).runRouteId)
        }
    }

    @Test
    fun `the row carries route_id only when the run followed a route`() {
        fun row(id: String?) = buildSaveRunRowMap(
            runId = "run", uid = "u", startedAtIso = "2026-12-16T00:00:00Z", durationS = 1,
            distanceM = 1.0, trackPath = null, metadata = null, isPublic = null, routeId = id,
        )
        assertEquals(routeId, row(routeId)[RunRow.COL_ROUTE_ID])
        assertFalse("a free run must not null a link made elsewhere", row(null).containsKey(RunRow.COL_ROUTE_ID))
    }

    @Test
    fun `a deleted route or a malformed id is a dead link`() {
        val fk = HttpException(409, "insert or update on table \\\"runs\\\" violates foreign key constraint \\\"runs_route_id_fkey\\\"")
        assertTrue(isDeadRunRouteLink(fk, routeId))
        val uuid = HttpException(400, "invalid input syntax for type uuid: \\\"$routeId\\\"")
        assertTrue(isDeadRunRouteLink(uuid, routeId))
    }

    @Test
    fun `any other refusal is not blamed on the link`() {
        assertFalse(isDeadRunRouteLink(HttpException(409, "violates foreign key constraint \"runs_user_id_fkey\""), routeId))
        assertFalse(isDeadRunRouteLink(HttpException(400, "invalid input syntax for type uuid: \"some-other-id\""), routeId))
        assertFalse(isDeadRunRouteLink(HttpException(401, "JWT expired"), routeId))
        assertFalse(isDeadRunRouteLink(java.io.IOException("runs_route_id_fkey"), routeId))
        assertFalse("a run with no link has no link to drop", isDeadRunRouteLink(HttpException(409, "runs_route_id_fkey"), null))
    }

    @Test
    fun `a checkpoint and a queued run keep the link, and older ones decode without it`() {
        val json = Json { ignoreUnknownKeys = true }
        val cp = Checkpoint(
            runId = "r", startedAtMs = 1, savedAtMs = 2, distanceM = 3.0,
            trackFilePath = "/t", trackPointCount = 4, routeId = routeId,
        )
        assertEquals(routeId, json.decodeFromString(Checkpoint.serializer(), json.encodeToString(Checkpoint.serializer(), cp)).routeId)
        val old = """{"runId":"r","startedAtMs":1,"savedAtMs":2,"distanceM":3.0,"trackFilePath":"/t","trackPointCount":4}"""
        assertNull(json.decodeFromString(Checkpoint.serializer(), old).routeId)

        val queued = QueuedRun(id = "r", startedAtIso = "x", durationS = 1, distanceM = 2.0, trackFilePath = "/t", routeId = routeId)
        assertEquals(routeId, decodeQueue(encodeQueue(listOf(queued))).single().routeId)
        val oldQueue = """[{"id":"r","startedAtIso":"x","durationS":1,"distanceM":2.0,"trackFilePath":"/t"}]"""
        assertNull(decodeQueue(oldQueue).single().routeId)
    }

    @Test
    fun `the id reaches the saved run on the stop path and the recovery path`() {
        val root = KotlinSources.mainRoot()
        fun code(path: String) = KotlinSources.codeView(File(root, "com/runapp/watchwear/$path").readText())
        val vm = code("RunViewModel.kt")
        assertTrue("start() must hand the route id to the service", vm.contains("routeId = route?.runRouteId"))
        assertTrue("the stop path must queue the link", vm.contains("routeId = m.routeId"))
        assertTrue("a recovered run must keep the link", vm.contains("routeId = cp.routeId"))
        assertTrue("the push must send the link", vm.contains("routeId = run.routeId"))
        val service = code("recording/RunRecordingService.kt")
        assertTrue(service.contains("routeId = intent.getStringExtra(EXTRA_ROUTE_ID)"))
        assertTrue("the checkpoint must carry the link", Regex("""Checkpoint\([\s\S]*?routeId = routeId""").containsMatchIn(service))
        val client = code("SupabaseClient.kt")
        assertTrue(
            "a refused link must be retried without it",
            Regex("""if \(!isDeadRunRouteLink\(e, routeId\)\) throw e[\s\S]*?execute\(insert\(null\)\)""").containsMatchIn(client),
        )
    }
}
