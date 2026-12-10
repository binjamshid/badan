package net.albayyan.badan.storage.migrations

import net.albayyan.badan.storage.Migration

/** Android audit remediation: retain baseline evidence while excluding invalidated inputs. */
object BaselineInvalidationMigration : MigrationProvider {
    override val taskId = "audit-remediation"
    override val main = listOf(Migration(
        version = MigrationAllocation.MAIN_BASELINE_INVALIDATION,
        statements = listOf("""
            CREATE TABLE baseline_invalidations (
              baseline_id TEXT PRIMARY KEY,
              invalidated_at INTEGER NOT NULL
            );
        """, """
            CREATE TABLE derivation_recompute_queue (
              period_key TEXT PRIMARY KEY,
              requested_at INTEGER NOT NULL
            );
        """),
    ))
}
