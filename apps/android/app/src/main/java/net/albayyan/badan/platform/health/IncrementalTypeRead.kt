package net.albayyan.badan.platform.health

internal sealed interface IncrementalChange<out T> {
    val id: String
    data class Upsert<T>(override val id: String, val record: T) : IncrementalChange<T>
    data class Delete(override val id: String) : IncrementalChange<Nothing>
}

/** A global changes feed has no history-window filter. Buffer until every page succeeds. */
internal data class IncrementalPage<T>(
    val changes: List<IncrementalChange<T>>, val nextToken: String,
    val hasMore: Boolean, val expired: Boolean = false,
)

internal enum class IncrementalReadResult { COMPLETE, EXPIRED, FAILED }

internal class IncrementalTypeRead<T>(
    private val fetchPage: suspend (String) -> IncrementalPage<T>?,
    private val emit: (T) -> Unit,
    private val emitDeletion: (String) -> Unit,
    private val stageToken: (String) -> Unit,
) {
    suspend fun run(token: String): IncrementalReadResult {
        var cursor = token
        val finalChanges = linkedMapOf<String, IncrementalChange<T>>()
        while (true) {
            val page = fetchPage(cursor) ?: return IncrementalReadResult.FAILED
            if (page.expired) return IncrementalReadResult.EXPIRED
            // The final upstream mutation wins, including an upsert followed by a deletion.
            for (change in page.changes) finalChanges[change.id] = change
            cursor = page.nextToken
            if (!page.hasMore) break
        }
        for (change in finalChanges.values) when (change) {
            is IncrementalChange.Upsert -> emit(change.record)
            is IncrementalChange.Delete -> emitDeletion(change.id)
        }
        stageToken(cursor)
        return IncrementalReadResult.COMPLETE
    }
}
