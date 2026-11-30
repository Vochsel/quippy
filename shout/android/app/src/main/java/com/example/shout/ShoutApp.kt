package com.example.shout

import android.app.Application
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import com.example.shout.data.GroupHub
import com.example.shout.data.SessionStore
import com.example.shout.data.ShoutApi
import com.example.shout.push.Notifications
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/** Where a deep link or notification tap wants to go. */
sealed interface DeepLink {
    data class Join(val code: String) : DeepLink
    data class OpenSpace(val gid: String, val sid: String?) : DeepLink
}

/** Hand-rolled DI: one of each, created by [ShoutApp]. */
class AppContainer(app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val session = SessionStore(app, scope)

    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .build()

    val api = ShoutApi(session, http)
    val hub = GroupHub(api, session, http)

    /** Pending deep link, consumed by the nav host once the user is signed in. */
    val deepLink = MutableStateFlow<DeepLink?>(null)

    /** Fired when a push arrives while we're running, so Today can refresh. */
    val refreshSignal = MutableSharedFlow<Unit>(extraBufferCapacity = 4)

    /** The space currently on screen (suppresses notifications for it). */
    val activeSpace = MutableStateFlow<String?>(null)

    /** Media requests to our own server carry the token, in case /media is protected. */
    val mediaHttp: OkHttpClient = http.newBuilder()
        .addInterceptor(Interceptor { chain ->
            val req = chain.request()
            val token = session.token
            if (token != null && api.isOurs(req.url.toString()) && req.header("Authorization") == null) {
                chain.proceed(req.newBuilder().header("Authorization", "Bearer $token").build())
            } else chain.proceed(req)
        })
        .build()
}

class ShoutApp : Application(), SingletonImageLoader.Factory {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
        Notifications.createChannel(this)
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader =
        ImageLoader.Builder(context)
            .components { add(OkHttpNetworkFetcherFactory(callFactory = { container.mediaHttp })) }
            .crossfade(true)
            .build()
}
