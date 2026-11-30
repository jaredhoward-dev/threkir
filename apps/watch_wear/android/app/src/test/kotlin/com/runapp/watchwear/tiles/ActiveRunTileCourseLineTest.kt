package com.runapp.watchwear.tiles

import com.runapp.watchwear.CourseCueView
import com.runapp.watchwear.CourseEvent
import com.runapp.watchwear.R
import com.runapp.watchwear.courseCueAfter
import com.runapp.watchwear.recording.RecordingRepository
import org.junit.Assert.assertEquals
import org.junit.Test

/// The active-run tile says the park course line (#1438): the words the
/// running screen shows after the course buzz, so a glance at the tile tells
/// the runner what the buzz meant.
class ActiveRunTileCourseLineTest {

    /// The English resource values, so the test reads what the wrist reads.
    private val strings: (Int, Array<out Any>) -> String = { id, args ->
        when (id) {
            R.string.tile_running -> "RUNNING"
            R.string.tile_paused -> "PAUSED"
            R.string.course_timing_started -> "Timing started"
            R.string.course_finished -> "Finished! %1\$s".format(*args)
            R.string.course_finished_best -> "Finished! Best %1\$s".format(*args)
            else -> error("unexpected string $id")
        }
    }

    private fun recording(cue: CourseCueView?) = RecordingRepository.Metrics(
        stage = RecordingRepository.Stage.Recording,
        runId = "run-1",
        courseCue = cue,
    )

    @Test
    fun `off a course the tile says Running`() {
        assertEquals("RUNNING", activeStatusLabel(recording(null), strings))
    }

    @Test
    fun `leaving the start box puts Timing started on the tile`() {
        val cue = courseCueAfter(null, listOf(CourseEvent.Started(1_000.0)))
        assertEquals("Timing started", activeStatusLabel(recording(cue), strings))
    }

    @Test
    fun `entering the finish box puts Finished and the course time on the tile`() {
        val cue = courseCueAfter(
            null,
            listOf(CourseEvent.Started(0.0), CourseEvent.Finished(0.0, 1_302_000.0)),
        )
        assertEquals("Finished! 21:42", activeStatusLabel(recording(cue), strings))
    }

    @Test
    fun `a second lap keeps the fastest time as Best`() {
        val cue = courseCueAfter(
            null,
            listOf(
                CourseEvent.Finished(0.0, 1_400_000.0),
                CourseEvent.Started(1_400_000.0),
                CourseEvent.Finished(1_400_000.0, 2_702_000.0),
            ),
        )
        assertEquals("Finished! Best 21:42", activeStatusLabel(recording(cue), strings))
    }

    @Test
    fun `paused outranks the course line`() {
        val metrics = recording(CourseCueView(finishedS = null))
            .copy(stage = RecordingRepository.Stage.Paused)
        assertEquals("PAUSED", activeStatusLabel(metrics, strings))
    }

    @Test
    fun `a new run's fresh metrics carry no course line`() {
        assertEquals(null, RecordingRepository.Metrics().courseCue)
    }
}
