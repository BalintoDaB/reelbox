import pathlib, re

def patch(path, old, new):
    file = pathlib.Path(path)
    text = file.read_text()
    assert text.count(old) == 1, (path, old)
    file.write_text(text.replace(old, new))

J = "android/app/src/main/java/com/balintodab/reelbox/"
M = J + "MainActivity.kt"
file = pathlib.Path(M)
text, n = re.subn(r"    val bob by androidx.*?label = \"bob\"\)\n(?=    val centre)",
    '    val bob by rememberInfiniteTransition(label = "bob").animateFloat(\n        -5f, 5f, infiniteRepeatable(tween(2600), RepeatMode.Reverse), label = "bob")\n',
    file.read_text(), flags=re.S)
assert n == 1
file.write_text(text)
patch(M, "offset(y = bob)", "offset(y = bob.dp)")
patch(M, "import androidx.activity.compose.setContent\n", "import androidx.activity.compose.setContent\nimport androidx.compose.animation.core.*\n")
patch(J + "Ui.kt", "Nav.focus[screen] = key; onFocus()", 'if (!key.startsWith("tab-")) Nav.focus[screen] = key; onFocus()')
patch("README.md", "## AirPlay\n", """## Android TV
In AFTVnews Downloader, enter `https://github.com/BalintoDaB/reelbox/releases/download/tv/ReelboxTV.apk`.

Sign in on the iPhone app, then scan the TV's QR code with the camera, or open Profile, Connect a TV, and type the code. Sources, My List, progress, watch time and the TMDB key sync. There are no downloads on TV.

## AirPlay
""")
