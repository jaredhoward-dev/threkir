package com.runapp.watchwear.ui

import com.runapp.watchwear.KotlinSources
import org.junit.Assert.assertTrue
import org.junit.Test

/// Every scrolling surface on the watch draws a scroll indicator for its own
/// scroll state.
///
/// Wear App Quality requires the scrollbar whenever a view scrolls, and Play
/// rejected the Wear release of 2026-12-06 for the route picker and the
/// background-activity instructions, which had none: only the pre-run home
/// drew one. Compose layout is not host-JVM testable in this module, so this
/// reads the source: each `ScalingLazyColumn(state = x)` needs a
/// `PositionIndicator(scalingLazyListState = x)` and each `.verticalScroll(x)`
/// a `PositionIndicator(scrollState = x)`, in the same top-level function.
/// Files are derived from the tree, so a screen added tomorrow is in scope.
class ScrollIndicatorWiringTest {

    private data class Fn(val file: String, val name: String, val body: String)

    private fun functions(): List<Fn> {
        val header = Regex("""(?m)^(?:private |internal |public )?fun\s+(\w+)""")
        return KotlinSources.mainSources().flatMap { file ->
            val code = KotlinSources.structureView(file.readText())
            val hits = header.findAll(code).toList()
            hits.mapIndexed { i, m ->
                val end = if (i + 1 < hits.size) hits[i + 1].range.first else code.length
                Fn(file.name, m.groupValues[1], code.substring(m.range.first, end))
            }
        }
    }

    /// The argument list of the call whose `(` is at [open], paren-matched.
    private fun args(text: String, open: Int): String {
        var depth = 0
        for (i in open until text.length) {
            when (text[i]) {
                '(' -> depth++
                ')' -> { depth--; if (depth == 0) return text.substring(open, i + 1) }
            }
        }
        return text.substring(open)
    }

    @Test
    fun `every scrolling surface draws a scroll indicator for its own state`() {
        var lists = 0
        var scrolls = 0
        for (fn in functions()) {
            val where = "${fn.file} ${fn.name}"
            for (m in Regex("""\bScalingLazyColumn\(""").findAll(fn.body)) {
                lists++
                val state = Regex("""\bstate\s*=\s*(\w+)""").find(args(fn.body, m.range.last))
                    ?: throw AssertionError(
                        "a ScalingLazyColumn in $where passes no `state =`, so no PositionIndicator can read it",
                    )
                val name = state.groupValues[1]
                assertTrue(
                    "the ScalingLazyColumn in $where scrolls `$name` but draws no " +
                        "PositionIndicator(scalingLazyListState = $name); Play rejects a Wear " +
                        "list without a visible scrollbar",
                    Regex("""PositionIndicator\(\s*scalingLazyListState\s*=\s*${Regex.escape(name)}\b""")
                        .containsMatchIn(fn.body),
                )
            }
            for (m in Regex("""\.verticalScroll\(\s*(\w+)""").findAll(fn.body)) {
                scrolls++
                val name = m.groupValues[1]
                assertTrue(
                    "`.verticalScroll($name)` in $where draws no PositionIndicator(scrollState = $name); " +
                        "Play rejects a Wear view that scrolls without a visible scrollbar",
                    Regex("""PositionIndicator\(\s*scrollState\s*=\s*${Regex.escape(name)}\b""")
                        .containsMatchIn(fn.body),
                )
            }
        }
        // A parser that stopped finding call sites would pass vacuously.
        assertTrue("found no ScalingLazyColumn in the Wear sources ($lists)", lists >= 6)
        assertTrue("found no verticalScroll in the Wear sources ($scrolls)", scrolls >= 1)
    }
}
