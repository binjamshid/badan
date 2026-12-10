package net.albayyan.badan

import kotlinx.coroutines.runBlocking
import net.albayyan.badan.platform.health.IncrementalChange
import net.albayyan.badan.platform.health.IncrementalPage
import net.albayyan.badan.platform.health.IncrementalReadResult
import net.albayyan.badan.platform.health.IncrementalTypeRead
import org.junit.Assert.*
import org.junit.Test

class IncrementalChangesRegressionTest {
    @Test fun globalFeedKeepsHistoricalUpsertsAndDeletionsAcrossPages() = runBlocking {
        val emitted = mutableListOf<Long>()
        val deleted = mutableListOf<String>()
        var staged: String? = null
        val now = 10L * 86_400_000
        val reader = IncrementalTypeRead(
            fetchPage = { token: String ->
                if (token == "old") IncrementalPage(listOf(IncrementalChange.Upsert("three-days", now - 3L * 86_400_000),
                    IncrementalChange.Delete("deleted-series")), "page2", true)
                else IncrementalPage(listOf(IncrementalChange.Upsert("seven-days", now - 7L * 86_400_000)), "committed", false)
            }, emit = { emitted.add(it) }, emitDeletion = { deleted.add(it) }, stageToken = { staged = it },
        )
        assertEquals(IncrementalReadResult.COMPLETE, reader.run("old"))
        assertEquals(listOf(now - 3L * 86_400_000, now - 7L * 86_400_000), emitted)
        assertEquals(listOf("deleted-series"), deleted)
        assertEquals("committed", staged)
    }

    @Test fun latestMutationWinsAcrossPagesForBothDeleteAndReplacement() = runBlocking {
        val emitted = mutableListOf<String>()
        val deleted = mutableListOf<String>()
        val reader = IncrementalTypeRead(
            fetchPage = { cursor: String ->
                if (cursor == "old") IncrementalPage(listOf(IncrementalChange.Upsert("gone", "old-value"),
                    IncrementalChange.Delete("replaced")), "second", true)
                else IncrementalPage(listOf(IncrementalChange.Delete("gone"),
                    IncrementalChange.Upsert("replaced", "replacement")), "end", false)
            }, emit = { emitted.add(it) }, emitDeletion = { deleted.add(it) }, stageToken = {},
        )
        assertEquals(IncrementalReadResult.COMPLETE, reader.run("old"))
        assertEquals(listOf("replacement"), emitted)
        assertEquals(listOf("gone"), deleted)
    }

    @Test fun failedSecondPageEmitsNothingAndDoesNotAdvanceTheOldCursor() = runBlocking {
        val emitted = mutableListOf<String>()
        var token = "old"
        val reader = IncrementalTypeRead(
            fetchPage = { cursor: String -> if (cursor == "old") IncrementalPage(listOf(IncrementalChange.Upsert("record", "historical"),
                IncrementalChange.Delete("deleted")), "second", true) else null },
            emit = { emitted.add(it) }, emitDeletion = { emitted.add(it) }, stageToken = { token = it },
        )
        assertEquals(IncrementalReadResult.FAILED, reader.run("old"))
        assertTrue(emitted.isEmpty())
        assertEquals("old", token)
    }

    @Test fun expiredCursorIsDistinguishedFromTransientFailure() = runBlocking {
        var touched = false
        val reader = IncrementalTypeRead<String>(
            fetchPage = { IncrementalPage(emptyList(), "expired", false, expired = true) },
            emit = { touched = true }, emitDeletion = { touched = true }, stageToken = { touched = true },
        )
        assertEquals(IncrementalReadResult.EXPIRED, reader.run("old"))
        assertFalse(touched)
    }
}
