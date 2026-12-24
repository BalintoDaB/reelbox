package com.balintodab.reelbox

import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs

const val BACKEND = "https://txfquafxzkvubhglwyik.supabase.co"
// Publishable key: safe to ship.
const val PUBLIC_KEY = "sb_publishable_OvdkwRe7LgRRXw9qUNnQPA_aWh1mCUc"
// Swift encodes dates as seconds since 2001-01-01, so records use the same clock.
const val APPLE_EPOCH = 978307200.0
fun appleNow() = System.currentTimeMillis() / 1000.0 - APPLE_EPOCH

fun JSONObject.str(key: String): String? = if (isNull(key)) null else optString(key)
fun JSONObject.num(key: String): Int? = if (isNull(key)) null else optInt(key)
fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }

class Media(source: JSONObject) {
    val json = JSONObject().also { out ->
        listOf("id", "media_type", "title", "name", "overview", "poster_path", "release_date", "first_air_date")
            .forEach { if (!source.isNull(it)) out.put(it, source.get(it)) }
        if (source.isNull("media_type")) out.put("media_type", if (source.isNull("title")) "tv" else "movie")
    }
    val id = json.optInt("id")
    val kind: String = json.optString("media_type")
    val label = json.str("title") ?: json.str("name") ?: "Untitled"
    val year = (json.str("release_date") ?: json.str("first_air_date") ?: "").take(4)
    val overview = json.str("overview") ?: ""
    val poster = json.str("poster_path")?.let { "https://image.tmdb.org/t/p/w342$it" }
    val key = "$kind-$id"
    override fun equals(other: Any?) = other is Media && other.key == key
    override fun hashCode() = key.hashCode()
}

data class Record(
    val media: Media, val season: Int? = null, val episode: Int? = null,
    val position: Double = 0.0, val duration: Double = 0.0, val watched: Double = 0.0,
    val updated: Double = -63114076800.0
) {
    val key get() = media.key + (season?.let { "-s${it}e${episode ?: 0}" } ?: "")
    val label get() = media.label + (season?.let { " S$it E${episode ?: 0}" } ?: "")
    val fraction get() = if (duration > 0) (position / duration).coerceAtMost(1.0).toFloat() else 0f
    fun json(): JSONObject = JSONObject()
        .put("item", JSONObject().put("media", media.json).putOpt("season", season).putOpt("episode", episode))
        .put("position", position).put("duration", duration).put("watched", watched)
        .put("updated", updated).put("downloaded", false)
    companion object {
        fun from(o: JSONObject): Record {
            val item = o.getJSONObject("item")
            return Record(Media(item.getJSONObject("media")), item.num("season"), item.num("episode"),
                o.optDouble("position", 0.0), o.optDouble("duration", 0.0), o.optDouble("watched", 0.0),
                o.optDouble("updated", -63114076800.0))
        }
    }
}

data class Source(val id: String = UUID.randomUUID().toString().uppercase(), val movie: String = "", val series: String = "") {
    fun json(): JSONObject = JSONObject().put("id", id).put("movie", movie).put("series", series)
}

fun sourceList(a: JSONArray) = a.objects().map { Source(it.optString("id"), it.optString("movie"), it.optString("series")) }
fun mediaList(a: JSONArray) = a.objects().map { Media(it) }

class ApiError(val status: Int, message: String) : Exception(message)

suspend fun tvCall(body: JSONObject, token: String? = null): JSONObject = withContext(Dispatchers.IO) {
    val c = URL("$BACKEND/functions/v1/reelbox-tv").openConnection() as HttpURLConnection
    c.connectTimeout = 15000
    c.readTimeout = 30000
    c.requestMethod = "POST"
    c.doOutput = true
    c.setRequestProperty("apikey", PUBLIC_KEY)
    c.setRequestProperty("Content-Type", "application/json")
    if (token != null) c.setRequestProperty("Authorization", "Bearer $token")
    c.outputStream.use { it.write(body.toString().toByteArray()) }
    val status = c.responseCode
    val text = (if (status < 300) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() } ?: ""
    val json = runCatching { JSONObject(text) }.getOrDefault(JSONObject())
    if (status >= 300) throw ApiError(status, json.str("error") ?: "Server error $status")
    json
}

object Store {
    private lateinit var prefs: SharedPreferences
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val lock = Mutex()
    val records = mutableStateMapOf<String, Record>()
    var sources by mutableStateOf(listOf<Source>())
    var watchlist by mutableStateOf(listOf<Media>())
    var others by mutableStateOf(mapOf<String, Double>())
    var tmdbKey by mutableStateOf("")
    var token by mutableStateOf<String?>(null)
    var guest by mutableStateOf(false)
    var status by mutableStateOf("")
    private var base = JSONObject()
    private var device = ""

    fun init(context: Context) {
        if (::prefs.isInitialized) return
        prefs = context.applicationContext.getSharedPreferences("reelbox", 0)
        device = prefs.getString("device", null) ?: UUID.randomUUID().toString().uppercase()
        prefs.edit().putString("device", device).apply()
        token = prefs.getString("token", null)
        guest = prefs.getBoolean("guest", false)
        runCatching {
            val s = JSONObject(prefs.getString("state", "{}")!!)
            s.optJSONArray("records")?.objects()?.map { Record.from(it) }?.forEach { records[it.key] = it }
            sources = sourceList(s.optJSONArray("sources") ?: JSONArray())
            watchlist = mediaList(s.optJSONArray("watchlist") ?: JSONArray())
            val o = s.optJSONObject("others") ?: JSONObject()
            others = o.keys().asSequence().associateWith { o.getDouble(it) }
            tmdbKey = s.optString("tmdb")
            base = s.optJSONObject("base") ?: JSONObject()
        }
    }

    fun save() {
        val state = JSONObject()
            .put("records", JSONArray(records.values.map { it.json() }))
            .put("sources", JSONArray(sources.map { it.json() }))
            .put("watchlist", JSONArray(watchlist.map { it.json }))
            .put("others", JSONObject(others))
            .put("tmdb", tmdbKey).put("base", base)
        prefs.edit().putString("state", state.toString()).putString("token", token).putBoolean("guest", guest).apply()
    }

    fun update(record: Record) { records[record.key] = record; save() }
    fun toggle(media: Media) {
        watchlist = if (media in watchlist) watchlist - media else listOf(media) + watchlist
        save()
        scope.launch { sync() }
    }
    fun watched(key: String) = (records[key]?.watched ?: 0.0) + (others[key] ?: 0.0)
    fun totalWatched() = records.values.sumOf { it.watched } + others.values.sum()
    fun resume() = records.values.filter { it.position > 5 && it.fraction < 0.95f }.sortedByDescending { it.updated }

    fun unpair() {
        token = null
        guest = false
        records.clear()
        sources = listOf()
        watchlist = listOf()
        others = mapOf()
        tmdbKey = ""
        base = JSONObject()
        status = ""
        save()
    }

    suspend fun sync() = lock.withLock {
        val current = token ?: return@withLock
        try {
            val rows = tvCall(JSONObject().put("action", "sync").put("operation", "pull"), current).getJSONArray("rows").objects()
            if (token != current) return@withLock
            val (push, next) = merge(rows)
            push.chunked(500).forEach {
                tvCall(JSONObject().put("action", "sync").put("operation", "push").put("rows", JSONArray(it)), current)
            }
            base = next
            save()
            status = "Synced at " + java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(java.util.Date())
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (e is ApiError && e.status == 401) unpair() else status = "Sync failed: ${e.message}"
        }
    }

    private fun <T> combine(local: List<T>, remote: List<T>?, last: String?, canon: (List<T>) -> String, id: (T) -> String): Pair<List<T>, Boolean> {
        if (remote == null) return local to local.isNotEmpty()
        if (last != null) return if (canon(local) == last) remote to false else local to (canon(local) != canon(remote))
        val both = (remote + local).distinctBy(id)
        return both to (canon(both) != canon(remote))
    }

    private fun merge(rows: List<JSONObject>): Pair<List<JSONObject>, JSONObject> {
        val push = mutableListOf<JSONObject>()
        val next = JSONObject(base.toString())
        val positions = next.optJSONObject("positions") ?: JSONObject().also { next.put("positions", it) }
        val seen = next.optJSONObject("watched") ?: JSONObject().also { next.put("watched", it) }
        val now = System.currentTimeMillis() / 1000.0
        fun upload(kind: String, key: String, data: String, updated: Double) {
            push.add(JSONObject().put("kind", kind).put("key", key).put("data", data).put("updated", updated))
        }
        fun row(kind: String) = rows.firstOrNull { it.getString("kind") == kind }?.getString("data")

        val cloud = rows.filter { it.getString("kind") == "record" }.associate { it.getString("key") to it.getString("data") }
        for (key in cloud.keys + records.keys) {
            val local = records[key]
            val remote = cloud[key]?.let { runCatching { Record.from(JSONObject(it)) }.getOrNull() }
            if (local != null && local.position > 1 && abs(local.position - positions.optDouble(key, -100.0)) > 1 &&
                local.updated >= (remote?.updated ?: -1e18)) {
                upload("record", key, local.copy(watched = 0.0).json().toString(), local.updated + APPLE_EPOCH)
                positions.put(key, local.position)
            } else if (remote != null) {
                if (local?.position != remote.position) {
                    records[key] = (local ?: remote.copy(watched = 0.0))
                        .copy(position = remote.position, duration = remote.duration, updated = remote.updated)
                }
                positions.put(key, remote.position)
            }
        }

        val totals = mutableMapOf<String, Double>()
        rows.filter { it.getString("kind") == "watch" }.forEach {
            val parts = it.getString("key").split("|")
            if (parts.size == 2 && parts[1] != device) totals[parts[0]] = (totals[parts[0]] ?: 0.0) + (it.getString("data").toDoubleOrNull() ?: 0.0)
        }
        others = totals
        records.values.filter { it.watched > 0 && it.watched != seen.optDouble(it.key, -1.0) }.forEach {
            upload("watch", it.key + "|" + device, it.watched.toString(), now)
            seen.put(it.key, it.watched)
        }

        val sourceCanon = { l: List<Source> -> l.joinToString("\n\n") { it.movie + "\n" + it.series } }
        val s = combine(sources, row("sources")?.let { sourceList(JSONArray(it)) }, next.str("sources"), sourceCanon) { it.movie + "\n" + it.series }
        sources = s.first
        if (s.second) upload("sources", "all", JSONArray(sources.map { it.json() }).toString(), now)
        next.put("sources", sourceCanon(sources))

        val listCanon = { l: List<Media> -> l.joinToString { it.key } }
        val w = combine(watchlist, row("watchlist")?.let { mediaList(JSONArray(it)) }, next.str("watchlist"), listCanon) { it.key }
        watchlist = w.first
        if (w.second) upload("watchlist", "all", JSONArray(watchlist.map { it.json }).toString(), now)
        next.put("watchlist", listCanon(watchlist))

        val remoteKey = row("settings")
        if (!remoteKey.isNullOrEmpty() && (tmdbKey.isEmpty() || tmdbKey == next.str("tmdb"))) tmdbKey = remoteKey
        else if (tmdbKey.isNotEmpty() && tmdbKey != remoteKey) upload("settings", "tmdb", tmdbKey, now)
        next.put("tmdb", tmdbKey)
        return push to next
    }
}

data class Shelf(val title: String, val path: String, val query: Map<String, String> = mapOf())

object Tmdb {
    private val cache = ConcurrentHashMap<String, JSONObject>()
    suspend fun get(path: String, query: Map<String, String> = mapOf()): JSONObject? {
        val key = Store.tmdbKey.trim()
        if (key.isEmpty()) return null
        val url = Uri.parse("https://api.themoviedb.org/3/$path").buildUpon()
        query.forEach { url.appendQueryParameter(it.key, it.value) }
        val bearer = key.startsWith("eyJ")
        if (!bearer) url.appendQueryParameter("api_key", key)
        val address = url.build().toString()
        cache[address]?.let { return it }
        return withContext(Dispatchers.IO) {
            runCatching {
                val c = URL(address).openConnection() as HttpURLConnection
                c.connectTimeout = 15000
                c.readTimeout = 15000
                if (bearer) c.setRequestProperty("Authorization", "Bearer $key")
                JSONObject(c.inputStream.bufferedReader().use { it.readText() }).also { cache[address] = it }
            }.getOrNull()
        }
    }
    suspend fun list(path: String, query: Map<String, String> = mapOf()): List<Media> =
        get(path, query)?.optJSONArray("results")?.objects()?.filter { it.str("media_type") != "person" }?.map { Media(it) } ?: listOf()
}
