package com.balintodab.reelbox

import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.widget.EditText
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import coil.request.ImageRequest

val Amber = Color(0xFFFF9E2E)
val Soft = Color.White.copy(alpha = 0.65f)
val Glass = Color.White.copy(alpha = 0.09f)

sealed class Screen {
    object Home : Screen()
    object Discover : Screen()
    object Search : Screen()
    object Profile : Screen()
    object Settings : Screen()
    object Pair : Screen()
    class Detail(val media: Media) : Screen()
    class Grid(val shelf: Shelf) : Screen()
}

object Nav {
    val stack = mutableStateListOf<Screen>(Screen.Home)
    val focus = HashMap<Screen, String>()
    fun open(screen: Screen) { stack.add(screen) }
    fun tab(screen: Screen) { focus.clear(); stack.clear(); stack.add(screen) }
    fun back() { if (stack.size > 1) focus.remove(stack.removeAt(stack.lastIndex)) }
}

/** Focusable and clickable: grows and glows under the remote, and gets focus back after Back. */
@Composable
fun Modifier.tv(key: String, auto: Boolean = false, radius: Dp = 18.dp, onFocus: () -> Unit = {}, onClick: () -> Unit): Modifier {
    val screen = remember { Nav.stack.last() }
    val requester = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(if (focused) 1.07f else 1f, spring(dampingRatio = 0.6f), label = "focus")
    val shape = RoundedCornerShape(radius)
    LaunchedEffect(Unit) {
        val saved = Nav.focus[screen]
        if (saved == key || (saved == null && auto)) runCatching { requester.requestFocus() }
    }
    return this.scale(scale)
        .shadow(if (focused) 20.dp else 0.dp, shape, ambientColor = Amber, spotColor = Amber)
        .border(if (focused) 3.dp else 1.dp, if (focused) Amber else Color.White.copy(alpha = 0.14f), shape)
        .clip(shape)
        .focusRequester(requester)
        .onFocusChanged {
            focused = it.isFocused
            if (it.isFocused) { if (!key.startsWith("tab-")) Nav.focus[screen] = key; onFocus() }
        }
        .clickable(onClick = onClick)
}

@Composable
fun Title(text: String, size: Int = 20, modifier: Modifier = Modifier) =
    Text(text, modifier, Color.White, size.sp, fontWeight = FontWeight.ExtraBold, maxLines = 2, overflow = TextOverflow.Ellipsis)

@Composable
fun Note(text: String, modifier: Modifier = Modifier, lines: Int = 2) =
    Text(text, modifier, Soft, 13.sp, maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable
fun Kicker(text: String) = Text(text.uppercase(), color = Amber, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp)

@Composable
fun Pill(text: String, key: String = text, selected: Boolean = false, auto: Boolean = false, onClick: () -> Unit) {
    Box(Modifier.tv(key, auto, 24.dp, onClick = onClick).background(if (selected) Amber else Glass).padding(horizontal = 18.dp, vertical = 9.dp)) {
        Text(text, color = if (selected) Color.Black else Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
    }
}

/** Artwork loaded tiny and stretched, which blurs it on every Android version. */
@Composable
fun Ambient(url: String?) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (url != null) AsyncImage(
            ImageRequest.Builder(LocalContext.current).data(url).size(20, 30).crossfade(700).build(),
            null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alpha = 0.55f, filterQuality = androidx.compose.ui.graphics.FilterQuality.High)
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black))))
    }
}

@Composable
fun Poster(media: Media, modifier: Modifier = Modifier) {
    Box(modifier.aspectRatio(2f / 3f).background(Color(0xFF1C1C22)), contentAlignment = Alignment.Center) {
        Note(media.label, Modifier.padding(8.dp), 4)
        AsyncImage(media.poster, media.label, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@Composable
fun PosterCard(media: Media, key: String, progress: Float? = null, caption: String = media.label) {
    Column(Modifier.width(124.dp)) {
        Box(Modifier.tv("$key-${media.key}") { Nav.open(Screen.Detail(media)) }) {
            Poster(media)
            if (progress != null) Box(Modifier.align(Alignment.BottomStart).padding(8.dp).fillMaxWidth().height(5.dp).clip(RoundedCornerShape(3.dp)).background(Color.Black)) {
                Box(Modifier.fillMaxWidth(progress).fillMaxHeight().background(Amber))
            }
        }
        Note(caption, Modifier.padding(top = 8.dp), 1)
    }
}

@Composable
fun PosterRow(title: String, items: List<Media>, more: Shelf? = null) {
    if (items.isEmpty()) return
    Column {
        Title(title, modifier = Modifier.padding(start = 40.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            items(items) { PosterCard(it, title) }
            if (more != null) item {
                Box(Modifier.width(124.dp).aspectRatio(2f / 3f).tv("$title-more") { Nav.open(Screen.Grid(more)) }.background(Glass), Alignment.Center) {
                    Title("See all ›", 16)
                }
            }
        }
    }
}

@Composable
fun ShelfRow(shelf: Shelf) {
    val items by produceState(listOf<Media>(), shelf, Store.tmdbKey) { value = Tmdb.list(shelf.path, shelf.query) }
    PosterRow(shelf.title, items, shelf)
}

@Composable
fun ResumeRow() {
    val resume = Store.resume()
    if (resume.isEmpty()) return
    Column {
        Title("Continue watching", modifier = Modifier.padding(start = 40.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            items(resume, key = { it.key }) { PosterCard(it.media, it.key, it.fraction, it.label) }
        }
    }
}

fun play(context: Context, record: Record) {
    context.startActivity(Intent(context, PlayerActivity::class.java).putExtra("record", record.json().toString()))
}

/** The system dialog works far better with a TV keyboard than an inline text field. */
fun ask(context: Context, title: String, value: String, done: (String) -> Unit) {
    val input = EditText(context).apply { setText(value); setSingleLine() }
    AlertDialog.Builder(context, android.R.style.Theme_DeviceDefault_Dialog_Alert)
        .setTitle(title).setView(input)
        .setPositiveButton("OK") { _, _ -> done(input.text.toString().trim()) }
        .setNegativeButton("Cancel", null)
        .show()
    input.requestFocus()
}

fun clock(seconds: Double): String {
    val s = seconds.toLong()
    return "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60)
}
