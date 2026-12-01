package com.threkir.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/// Pure-JVM tests for [parsePlayIntegrityArgs]: the arguments the Dart run
/// attestor sends over `run_app/play_integrity` (decisions § 2670).
class PlayIntegrityBridgeArgsTest {

    private val hash = "a".repeat(64)

    @Test
    fun `parses a hash and a numeric project number`() {
        assertEquals(
            PlayIntegrityArgs(hash, 123456789012L),
            parsePlayIntegrityArgs(mapOf("requestHash" to hash, "cloudProjectNumber" to 123456789012L)),
        )
    }

    @Test
    fun `accepts an Int or a String project number`() {
        assertEquals(42L, parsePlayIntegrityArgs(mapOf("requestHash" to hash, "cloudProjectNumber" to 42)).cloudProjectNumber)
        assertEquals(42L, parsePlayIntegrityArgs(mapOf("requestHash" to hash, "cloudProjectNumber" to "42")).cloudProjectNumber)
    }

    @Test
    fun `refuses a missing map, hash or project`() {
        assertThrows(PlayIntegrityArgsException::class.java) { parsePlayIntegrityArgs(null) }
        assertThrows(PlayIntegrityArgsException::class.java) {
            parsePlayIntegrityArgs(mapOf("cloudProjectNumber" to 42L))
        }
        assertThrows(PlayIntegrityArgsException::class.java) {
            parsePlayIntegrityArgs(mapOf("requestHash" to hash))
        }
    }

    @Test
    fun `refuses a hash that is not 64 lower-case hex`() {
        for (bad in listOf("A".repeat(64), "a".repeat(63), "z".repeat(64), "")) {
            assertThrows(PlayIntegrityArgsException::class.java) {
                parsePlayIntegrityArgs(mapOf("requestHash" to bad, "cloudProjectNumber" to 42L))
            }
        }
    }

    @Test
    fun `refuses a non-positive project number`() {
        assertThrows(PlayIntegrityArgsException::class.java) {
            parsePlayIntegrityArgs(mapOf("requestHash" to hash, "cloudProjectNumber" to 0L))
        }
    }
}
