package com.balintodab.reelbox

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.*
import org.json.JSONObject
import java.util.Locale

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Store.init(this)
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) { Store.sync(); delay(30_000) }
            }
        }
        setContent { App() }
    }
}

@Composable
fun App() {
    if (Store.token == null && !Store.guest) { PairScreen(); return }
    val screen = Nav.stack.last()
    val saved = rememberSaveableStateHolder()
    BackHandler(Nav.stack.size > 1) { Nav.back() }
    Column(Modifier.fillMaxSize().background(Color.Black)) {
        Row(Modifier.padding(horizontal = 40.dp, vertical = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Title("Reelbox", 24, Modifier.padding(end = 20.dp))
            listOf("Home" to Screen.Home, "Discover" to Screen.Discover, "Search" to Screen.Search,
                "Profile" to Screen.Profile, "Settings" to Screen.Settings).forEach { (name, target) ->
                Pill(name, "tab-$name", Nav.stack.first() == target, auto = name == "Home" && screen == Screen.Home) { Nav.tab(target) }
            }
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            saved.SaveableStateProvider(screen.hashCode()) {
                key(screen) {
                    when (screen) {
                        Screen.Home -> Home()
                        Screen.Discover -> Discover()
                        Screen.Search -> Search()
                        Screen.Profile -> Profile()
                        Screen.Settings -> Settings()
                        Screen.Pair -> PairScreen()
                        is Screen.Detail -> Detail(screen.media)
                        is Screen.Grid -> Grid(screen.shelf)
                    }
                }
            }
        }
    }
}

@Composable
fun Page(art: String?, content: LazyListScope.() -> Unit) {
    Ambient(art)
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(14.dp), content = content)
}

@Composable
fun PairScreen() {
    var code by remember { mutableStateOf("") }
    var link by remember { mutableStateOf("") }
    var error by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        while (isActive) {
            try {
                val start = tvCall(JSONObject().put("action", "start").put("device_name", android.os.Build.MODEL))
                code = start.getString("code")
                link = start.getString("deep_link")
                error = ""
                val secret = start.getString("poll_secret")
                while (isActive) {
                    delay(2500)
                    val reply = tvCall(JSONObject().put("action", "poll").put("poll_secret", secret))
                    if (reply.optString("status") == "approved") {
                        Store.token = reply.getString("device_token")
                        Store.guest = false
                        Store.save()
                        Nav.tab(Screen.Home)
                        Store.scope.launch { Store.sync() }
                        return@LaunchedEffect
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (!(e is ApiError && e.status == 410)) error = e.message ?: "No connection"
                delay(3000)
            }
        }
    }
    val qr = remember(link) {
        if (link.isEmpty()) null else QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, 0, 0)
    }
    Box(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(Color(0xFF3A230A), Color.Black))), Alignment.Center) {
        Row(horizontalArrangement = Arrangement.spacedBy(56.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(260.dp).clip(RoundedCornerShape(24.dp)).background(Color.White).padding(8.dp)) {
                if (qr != null) Canvas(Modifier.fillMaxSize()) {
                    val cell = size.width / qr.width
                    for (x in 0 until qr.width) for (y in 0 until qr.height) if (qr.get(x, y))
                        drawRect(Color.Black, androidx.compose.ui.geometry.Offset(x * cell, y * cell), androidx.compose.ui.geometry.Size(cell + 0.5f, cell + 0.5f))
                }
            }
            Column(Modifier.width(420.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Kicker("Connect your phone")
                Title("Scan with your iPhone camera", 30)
                Note("Or in Reelbox on your phone, open Profile, then Connect a TV, and type this code:", lines = 3)
                Title(code.chunked(3).joinToString(" "), 44)
                if (error.isNotEmpty()) Note(error)
                Pill("Use without an account", auto = true) {
                    Store.guest = true
                    Store.save()
                    Nav.tab(Screen.Home)
                }
            }
        }
    }
}

@Composable
fun Home() {
    val trending by produceState(listOf<Media>(), Store.tmdbKey) { value = Tmdb.list("trending/all/week") }
    var focus by remember { mutableStateOf<Media?>(null) }
    val top = trending.take(8)
    val shown = focus ?: top.firstOrNull()
    val last = Store.records.values.filter { it.position > 5 }.maxByOrNull { it.updated }?.media
    Page(shown?.poster) {
        if (Store.tmdbKey.isEmpty()) item {
            Note("Your TMDB key syncs from your phone. You can also add it in Settings.", Modifier.padding(40.dp))
        }
        if (top.isNotEmpty()) item {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                Carousel(top, shown) { focus = it }
                Title(shown?.label ?: "", 28)
                Note(shown?.year ?: "")
            }
        }
        item { ResumeRow() }
        item { PosterRow("My List", Store.watchlist) }
        if (last != null) item { ShelfRow(Shelf("Because you watched ${last.label}", "${last.key.replace('-', '/')}/recommendations")) }
        item { PosterRow("Trending this week", trending.drop(8)) }
    }
}

@Composable
fun Carousel(items: List<Media>, focus: Media?, onFocus: (Media) -> Unit) {
    val bob by androidx.compose.animation.core.rememberInfiniteTransition(label = "bob").animateValue(
        (-5).dp, 5.dp, androidx.compose.animation.core.Dp.VectorConverter,
        androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(2600), androidx.compose.animation.core.RepeatMode.Reverse), label = "bob")
    val centre = items.indexOf(focus)
    LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        itemsIndexed(items) { index, media ->
            val side = (index - centre).coerceIn(-1, 1)
            Box(Modifier.offset(y = bob).width(if (side == 0) 140.dp else 112.dp)
                .graphicsLayerTilt(side * -28f)
                .tv("hero-${media.key}", onFocus = { onFocus(media) }) { Nav.open(Screen.Detail(media)) }) {
                Poster(media)
            }
        }
    }
}

fun Modifier.graphicsLayerTilt(degrees: Float) = this.then(
    Modifier.graphicsLayer { rotationY = degrees; cameraDistance = 10 * density }
)

@Composable
fun Discover() {
    var kind by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf("movie") }
    val movie = kind == "movie"
    val date = if (movie) "primary_release_date" else "first_air_date"
    val scope = rememberCoroutineScope()
    fun find(title: String, extra: Map<String, String>) = Shelf(title, "discover/$kind", mapOf("sort_by" to "popularity.desc") + extra)
    val genres = if (movie) listOf("Action" to "28", "Comedy" to "35", "Horror" to "27", "Sci-Fi" to "878", "Thriller" to "53", "Romance" to "10749", "Crime" to "80", "Animation" to "16", "Family" to "10751", "Documentary" to "99")
        else listOf("Action" to "10759", "Comedy" to "35", "Drama" to "18", "Sci-Fi & Fantasy" to "10765", "Mystery" to "9648", "Crime" to "80", "Animation" to "16", "Family" to "10751", "Documentary" to "99")
    val region = Locale.getDefault().country.ifEmpty { "US" }
    val tomorrow = java.text.SimpleDateFormat("yyyy-MM-dd", Locale.US).format(java.util.Date(System.currentTimeMillis() + 86_400_000))
    val browse = listOf(
        "Streaming on (JustWatch)" to listOf("Netflix" to "8", "Prime Video" to "9|119", "Disney+" to "337", "HBO Max" to "1899", "Apple TV+" to "350", "SkyShowtime" to "1773")
            .map { find(it.first, mapOf("with_watch_providers" to it.second, "watch_region" to region, "with_watch_monetization_types" to "flatrate")) },
        "Decades" to listOf(2020, 2010, 2000, 1990, 1980, 1970)
            .map { find("${it}s", mapOf("$date.gte" to "$it-01-01", "$date.lte" to "${it + 9}-12-31", "vote_count.gte" to "200")) },
        "Around the world" to listOf("Hungarian" to "hu", "Korean" to "ko", "Japanese" to "ja", "French" to "fr", "Spanish" to "es")
            .map { find(it.first, mapOf("with_original_language" to it.second)) })
    val shelves = listOf(
        Shelf(if (movie) "In cinemas" else "On the air", if (movie) "movie/now_playing" else "tv/on_the_air"),
        find("Hidden gems", mapOf("sort_by" to "vote_average.desc", "vote_average.gte" to "7.3", "vote_count.gte" to "150", "vote_count.lte" to "1500")),
        Shelf("All-time best", "$kind/top_rated"),
        if (movie) find("Under 95 minutes", mapOf("with_runtime.lte" to "95", "with_runtime.gte" to "60", "vote_average.gte" to "6.8", "vote_count.gte" to "300"))
        else find("Mini-series", mapOf("with_type" to "2", "vote_count.gte" to "100")),
        find("Coming soon", mapOf("$date.gte" to tomorrow)))
    Page(null) {
        item {
            Row(Modifier.padding(horizontal = 40.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Pill("Movies", selected = movie) { kind = "movie" }
                Pill("Series", selected = !movie) { kind = "tv" }
                Pill("🎲 Surprise me") {
                    scope.launch {
                        Tmdb.list("discover/$kind", mapOf("page" to (1..15).random().toString(), "sort_by" to "popularity.desc", "vote_average.gte" to "6.5", "vote_count.gte" to "200"))
                            .randomOrNull()?.let { Nav.open(Screen.Detail(it)) }
                    }
                }
            }
        }
        item { ShelfRow(Shelf("Popular now", "$kind/popular")) }
        item {
            LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                items(genres) { GenreTile(find(it.first, mapOf("with_genres" to it.second))) }
            }
        }
        items(shelves) { ShelfRow(it) }
        items(browse) { (title, list) ->
            Column(Modifier.padding(top = 8.dp)) {
                Title(title, modifier = Modifier.padding(start = 40.dp))
                LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    items(list) { Pill(it.title, "$title-${it.title}") { Nav.open(Screen.Grid(it)) } }
                }
            }
        }
    }
}

@Composable
fun GenreTile(shelf: Shelf) {
    val art by produceState<String?>(null, shelf) { value = Tmdb.list(shelf.path, shelf.query).filter { it.poster != null }.randomOrNull()?.poster }
    Box(Modifier.size(180.dp, 100.dp).tv("genre-${shelf.title}") { Nav.open(Screen.Grid(shelf)) }.background(Glass)) {
        coil.compose.AsyncImage(art, null, Modifier.fillMaxSize(), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black))))
        Title(shelf.title, 16, Modifier.align(Alignment.BottomStart).padding(10.dp))
    }
}

@Composable
fun PosterGrid(items: List<Media>, header: @Composable () -> Unit, onEnd: () -> Unit = {}) {
    LazyVerticalGrid(GridCells.Adaptive(124.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(40.dp, 8.dp, 40.dp, 40.dp),
        horizontalArrangement = Arrangement.spacedBy(18.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        item(span = { GridItemSpan(maxLineSpan) }) { header() }
        itemsIndexed(items) { index, media ->
            if (index >= items.size - 8) LaunchedEffect(items.size) { onEnd() }
            PosterCard(media, "grid")
        }
    }
}

@Composable
fun Grid(shelf: Shelf) {
    var pages by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(1) }
    val items by produceState(listOf<Media>(), pages) {
        value = (1..pages).flatMap { Tmdb.list(shelf.path, shelf.query + ("page" to it.toString())) }.distinct()
    }
    Ambient(items.firstOrNull()?.poster)
    PosterGrid(items, { Title(shelf.title, 28) }) { if (items.size >= pages * 18) pages++ }
}

@Composable
fun Search() {
    var query by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf("") }
    val results by produceState(listOf<Media>(), query) {
        value = if (query.isEmpty()) listOf() else Tmdb.list("search/multi", mapOf("query" to query))
    }
    val context = LocalContext.current
    Ambient(results.firstOrNull()?.poster)
    PosterGrid(results, {
        Box(Modifier.padding(8.dp)) {
            Pill(if (query.isEmpty()) "🔍 Search movies and series" else "🔍 $query", "search", auto = query.isEmpty()) {
                ask(context, "Movies and series", query) { query = it }
            }
        }
    })
}

@Composable
fun Detail(media: Media) {
    val context = LocalContext.current
    val movie = media.kind == "movie"
    val seasons by produceState(listOf<JSONObject>()) {
        if (!movie) value = Tmdb.get("tv/${media.id}")?.optJSONArray("seasons")?.objects() ?: listOf()
    }
    var picked by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(-1) }
    val season = if (picked >= 0) picked else (seasons.firstOrNull { it.optInt("season_number") > 0 } ?: seasons.firstOrNull())?.optInt("season_number")
    val episodes by produceState(listOf<JSONObject>(), season) {
        value = if (season == null) listOf() else Tmdb.get("tv/${media.id}/season/$season")?.optJSONArray("episodes")?.objects() ?: listOf()
    }
    val trailer by produceState<String?>(null) {
        val videos = Tmdb.get("${media.kind}/${media.id}/videos")?.optJSONArray("results")?.objects()?.filter { it.optString("site") == "YouTube" }
        value = (videos?.firstOrNull { it.optString("type") == "Trailer" } ?: videos?.firstOrNull { it.optString("type") == "Teaser" })?.str("key")
    }
    Page(media.poster) {
        item {
            Row(Modifier.padding(horizontal = 40.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
                Poster(media, Modifier.width(170.dp).clip(RoundedCornerShape(18.dp)))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Title(media.label, 32)
                    Note(media.year)
                    Note(media.overview, lines = 6)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (movie) Pill("▶ Play movie", "play", true, auto = true) { play(context, Record(media)) }
                        trailer?.let { id ->
                            Pill("Trailer") {
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.youtube.com/watch?v=$id"))) }
                            }
                        }
                        Pill(if (media in Store.watchlist) "✓ In My List" else "+ My List", "list", auto = !movie) { Store.toggle(media) }
                    }
                    Store.records[media.key]?.takeIf { it.position > 5 }?.let {
                        Note("Resume at ${clock(it.position)}, watched ${clock(Store.watched(it.key))}")
                    }
                }
            }
        }
        if (!movie) item {
            LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                items(seasons) {
                    val number = it.optInt("season_number")
                    Pill(it.optString("name"), "season-$number", number == season) { picked = number }
                }
            }
        }
        items(episodes) { episode ->
            val record = Record(media, season, episode.optInt("episode_number"))
            val old = Store.records[record.key]
            Column(Modifier.padding(horizontal = 48.dp).fillMaxWidth().tv(record.key) { play(context, record) }.background(Glass).padding(16.dp)) {
                Title("▶  ${record.episode}. ${episode.optString("name")}", 16)
                if (old != null && old.position > 5) Note("Resume at ${clock(old.position)}, watched ${clock(Store.watched(old.key))}")
            }
        }
        item { ShelfRow(Shelf("More like this", "${media.kind}/${media.id}/recommendations")) }
    }
}

@Composable
fun Profile() {
    Page(Store.resume().firstOrNull()?.media?.poster ?: Store.watchlist.firstOrNull()?.poster) {
        item {
            Row(Modifier.padding(horizontal = 40.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Stat(if (Store.token == null) "Guest" else "Member", "Profile")
                Stat(clock(Store.totalWatched()), "Watch time")
                Stat(Store.watchlist.size.toString(), "My List")
                Stat(Store.sources.size.toString(), "Sources")
            }
        }
        item { ResumeRow() }
        item { PosterRow("My List", Store.watchlist) }
    }
}

@Composable
fun Stat(value: String, title: String) {
    Column(Modifier.width(190.dp).clip(RoundedCornerShape(19.dp)).background(Glass).padding(16.dp)) {
        Title(value, 24)
        Kicker(title)
    }
}

@Composable
fun Settings() {
    val context = LocalContext.current
    fun changed(list: List<Source>) {
        Store.sources = list
        Store.save()
        Store.scope.launch { Store.sync() }
    }
    Page(null) {
        item {
            Column(Modifier.padding(horizontal = 40.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Kicker("Account")
                if (Store.token == null) Pill("Connect with phone", auto = false) { Nav.open(Screen.Pair) }
                else Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Pill("Sync now") { Store.scope.launch { Store.sync() } }
                    Pill("Disconnect this TV") { Store.unpair(); Nav.tab(Screen.Home) }
                }
                if (Store.status.isNotEmpty()) Note(Store.status)
                Kicker("TMDB")
                Pill(if (Store.tmdbKey.isEmpty()) "Add API key" else "API key saved, change", "tmdb") {
                    ask(context, "TMDB API key or read access token", Store.tmdbKey) {
                        Store.tmdbKey = it
                        Store.save()
                        Store.scope.launch { Store.sync() }
                    }
                }
                Note("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                Kicker("Sources (tried in order). Use {id}, {season} and {episode}.")
            }
        }
        itemsIndexed(Store.sources) { index, source ->
            Column(Modifier.padding(horizontal = 40.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Note("Movie: ${source.movie}\nSeries: ${source.series}")
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Pill("Movie URL", "movie-${source.id}") {
                        ask(context, "Movie URL", source.movie) { new -> changed(Store.sources.map { if (it.id == source.id) it.copy(movie = new) else it }) }
                    }
                    Pill("Series URL", "series-${source.id}") {
                        ask(context, "Series URL", source.series) { new -> changed(Store.sources.map { if (it.id == source.id) it.copy(series = new) else it }) }
                    }
                    if (index > 0) Pill("Move up", "up-${source.id}") {
                        changed(Store.sources.toMutableList().apply { add(index - 1, removeAt(index)) })
                    }
                    Pill("Delete", "delete-${source.id}") { changed(Store.sources.filter { it.id != source.id }) }
                }
            }
        }
        item { Box(Modifier.padding(horizontal = 40.dp, vertical = 8.dp)) { Pill("+ Add source") { changed(Store.sources + Source()) } } }
    }
}
