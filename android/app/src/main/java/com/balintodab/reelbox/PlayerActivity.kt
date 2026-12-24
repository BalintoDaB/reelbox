package com.balintodab.reelbox

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import org.json.JSONObject

class PlayerActivity:ComponentActivity(){
 private var player:ExoPlayer?=null
 private val handler=Handler(Looper.getMainLooper())
 private var title=""
 private val progress=object:Runnable{
  override fun run(){
   val p=player?:return
   if(p.isPlaying||p.currentPosition>0){
    getSharedPreferences("library",0).edit().putString("last_playback",
     JSONObject().put("title",title).put("position",p.currentPosition).put("duration",p.duration).toString()).apply()
   }
   handler.postDelayed(this,5000)
  }
 }
 override fun onCreate(savedInstanceState:Bundle?){
  super.onCreate(savedInstanceState)
  window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
  title=intent.getStringExtra("title")?:"Reelbox"
  val url=intent.getStringExtra("url")?:run{finish();return}
  val root=FrameLayout(this).apply{setBackgroundColor(Color.BLACK)}
  val view=PlayerView(this).apply{layoutParams=FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT);useController=true}
  root.addView(view)
  val label=TextView(this).apply{text=title;setTextColor(Color.WHITE);textSize=16f;setPadding(24,18,24,18)}
  root.addView(label,FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,ViewGroup.LayoutParams.WRAP_CONTENT))
  setContentView(root)
  player=ExoPlayer.Builder(this).build().also{p->
   view.player=p
   p.setMediaItem(MediaItem.fromUri(url))
   p.prepare()
   p.playWhenReady=true
   p.addListener(object:Player.Listener{
    override fun onPlayerError(error:androidx.media3.common.PlaybackException){
     label.text="Playback error: ${error.errorCodeName}"
    }
   })
  }
  handler.post(progress)
 }
 override fun onStop(){super.onStop();player?.pause()}
 override fun onDestroy(){handler.removeCallbacks(progress);player?.release();player=null;super.onDestroy()}
}
