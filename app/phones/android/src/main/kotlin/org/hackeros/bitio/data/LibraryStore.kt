package org.hackeros.bitio.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Process-wide state of the library list: shows the saved/bundled index immediately, refreshes it
 * in the background and keeps the search / filter state so it survives navigating to a library.
 */
class LibraryStore(private val repo: BitRepository, private val scope: CoroutineScope) {
    var index: Index? by mutableStateOf(repo.peekIndex())
        private set
    var loading: Boolean by mutableStateOf(false)
        private set
    var offlineNote: String? by mutableStateOf(null)
        private set
    var error: String? by mutableStateOf(null)
        private set

    var query: String by mutableStateOf("")
    var lang: Lang? by mutableStateOf(null)
    var tag: String by mutableStateOf("")

    private var job: Job? = null

    private var lastSuccess = 0L

    /** Called when the app returns to the screen: the process can live for weeks between cold starts. */
    fun refreshIfNeeded() {
        if (offlineNote != null || error != null || System.currentTimeMillis() - lastSuccess > REFRESH_AFTER_MS) refresh()
    }

    fun refresh() {
        if (loading) return
        job?.cancel() // a retry that is still waiting
        loading = true
        job = scope.launch {
            // the network is often not ready right after start or wake-up, so try again
            for (wait in RETRY_DELAYS_MS) {
                delay(wait)
                loading = true
                if (load()) break
            }
        }
    }

    /** One attempt; true when the list is up to date. */
    private suspend fun load(): Boolean {
        error = null
        try {
            val res = repo.loadIndex()
            index = res.value
            if (!res.stale) {
                offlineNote = null
                lastSuccess = System.currentTimeMillis()
                return true
            }
            val age = res.ageMs
            val copy = if (age != null) "the copy saved ${formatAge(age)}" else "the index bundled with the app"
            offlineNote = "Could not update (${res.reason}) - showing $copy."
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message ?: "could not load the library index"
        } finally {
            loading = false
        }
        return false
    }

    val libraries: List<LibEntry> get() = index?.libraries.orEmpty()

    fun filtered(): List<LibEntry> {
        val q = query.trim().lowercase()
        return libraries.filter { e ->
            if (lang != null && e.lang != lang) return@filter false
            if (tag.isNotEmpty() && e.tags.none { it.equals(tag, ignoreCase = true) }) return@filter false
            if (q.isEmpty()) return@filter true
            e.name.lowercase().contains(q) ||
                e.description.lowercase().contains(q) ||
                e.author.lowercase().contains(q) ||
                e.tags.any { it.lowercase().contains(q) }
        }
    }

    fun find(name: String): LibEntry? = libraries.firstOrNull { it.name.equals(name, ignoreCase = true) }

    private companion object {
        const val REFRESH_AFTER_MS = 10 * 60_000L
        val RETRY_DELAYS_MS = longArrayOf(0L, 4_000L, 15_000L)
    }
}
