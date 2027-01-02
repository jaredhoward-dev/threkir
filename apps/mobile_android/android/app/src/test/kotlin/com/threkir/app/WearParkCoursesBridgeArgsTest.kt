package com.threkir.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/// The method-channel seam of [WearParkCoursesBridge]: the Data Layer itself
/// needs the GMS runtime, so what a host JVM can pin is which arguments
/// become a DataItem.
class WearParkCoursesBridgeArgsTest {

    private val nowMs = 1_700_000_000_000L

    @Test
    fun `null args are refused`() {
        assertNull(parseWearParkCoursesPushArgs(null, nowMs))
    }

    @Test
    fun `a missing or non-array courses_json is refused rather than defaulted`() {
        assertNull(parseWearParkCoursesPushArgs(emptyMap(), nowMs))
        assertNull(parseWearParkCoursesPushArgs(mapOf("courses_json" to "  "), nowMs))
        assertNull(parseWearParkCoursesPushArgs(mapOf("courses_json" to 7), nowMs))
        assertNull(parseWearParkCoursesPushArgs(mapOf("courses_json" to """{"courses":[]}"""), nowMs))
    }

    @Test
    fun `an empty array passes through, because it clears the wrist`() {
        val parsed = parseWearParkCoursesPushArgs(mapOf("courses_json" to "[]"), nowMs)!!
        assertEquals("[]", parsed.coursesJson)
    }

    @Test
    fun `the json passes through verbatim with its stamp`() {
        val json = """[{"id":"c1"}]"""
        val parsed = parseWearParkCoursesPushArgs(
            mapOf("courses_json" to json, "updated_at_ms" to 42L),
            nowMs,
        )!!
        assertEquals(json, parsed.coursesJson)
        assertEquals(42L, parsed.updatedAtMs)
    }

    @Test
    fun `a missing stamp falls back to now`() {
        val parsed = parseWearParkCoursesPushArgs(mapOf("courses_json" to "[]"), nowMs)!!
        assertEquals(nowMs, parsed.updatedAtMs)
    }

    @Test
    fun `the phone's park course voice switch passes through as a bool`() {
        val off = parseWearParkCoursesPushArgs(
            mapOf("courses_json" to "[]", "park_course_voice" to false),
            nowMs,
        )!!
        assertEquals(false, off.parkCourseVoice)
        val on = parseWearParkCoursesPushArgs(
            mapOf("courses_json" to "[]", "park_course_voice" to true),
            nowMs,
        )!!
        assertEquals(true, on.parkCourseVoice)
    }

    @Test
    fun `an absent or non-bool voice value is left out, never coerced`() {
        assertNull(parseWearParkCoursesPushArgs(mapOf("courses_json" to "[]"), nowMs)!!.parkCourseVoice)
        assertNull(
            parseWearParkCoursesPushArgs(
                mapOf("courses_json" to "[]", "park_course_voice" to "false"),
                nowMs,
            )!!.parkCourseVoice,
        )
        assertNull(
            parseWearParkCoursesPushArgs(
                mapOf("courses_json" to "[]", "park_course_voice" to 0),
                nowMs,
            )!!.parkCourseVoice,
        )
    }

    /// Decisions § 2656: the master voice switch rides beside it, on the
    /// same bool-only terms, independent of the park course switch.
    @Test
    fun `the phone's master voice switch passes through as a bool only`() {
        val off = parseWearParkCoursesPushArgs(
            mapOf("courses_json" to "[]", "voice_feedback_enabled" to false, "park_course_voice" to true),
            nowMs,
        )!!
        assertEquals(false, off.voiceFeedbackEnabled)
        assertEquals(true, off.parkCourseVoice)
        assertNull(parseWearParkCoursesPushArgs(mapOf("courses_json" to "[]"), nowMs)!!.voiceFeedbackEnabled)
        assertNull(
            parseWearParkCoursesPushArgs(
                mapOf("courses_json" to "[]", "voice_feedback_enabled" to "false"),
                nowMs,
            )!!.voiceFeedbackEnabled,
        )
    }

    @Test
    fun `the account is kept only as real text`() {
        fun owner(v: Any?) = parseWearParkCoursesPushArgs(mapOf("courses_json" to "[]", "user_id" to v), 1L)!!.userId
        assertEquals("user-a", owner("user-a"))
        for (bad in listOf(null, "", "  ", 7)) assertNull("$bad", owner(bad))
    }
}
