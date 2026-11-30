package com.example.shout.ui

import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.example.shout.AppContainer
import com.example.shout.DeepLink
import com.example.shout.ui.agent.AgentScreen
import com.example.shout.ui.agent.AgentSettingsScreen
import com.example.shout.ui.components.LocalToaster
import com.example.shout.ui.components.Toaster
import com.example.shout.ui.group.GroupInfoScreen
import com.example.shout.ui.group.GroupScreen
import com.example.shout.ui.media.MediaViewerScreen
import com.example.shout.ui.profile.ProfileScreen
import com.example.shout.ui.space.SpaceScreen
import com.example.shout.ui.theme.ShoutTheme
import com.example.shout.ui.theme.Tokens
import com.example.shout.ui.today.TodayScreen
import com.example.shout.ui.welcome.WelcomeScreen
import kotlinx.coroutines.launch

val LocalContainer = staticCompositionLocalOf<AppContainer> { error("No container") }

object Routes {
    const val WELCOME = "welcome"
    const val START = "start"
    const val TODAY = "today"
    const val PROFILE = "profile"
    fun group(gid: String) = "group/$gid"
    fun groupInfo(gid: String) = "group/$gid/info"
    fun agentSettings(gid: String) = "group/$gid/agent"
    fun space(gid: String, sid: String) = "space/$gid/$sid"
    fun agent(gid: String, sid: String) = "agent/$gid/$sid"
    fun media(url: String, type: String) = "media?url=${Uri.encode(url)}&type=${Uri.encode(type)}"
}

/** Navigate to a top-level screen, clearing everything behind it. */
fun NavHostController.resetTo(route: String) {
    navigate(route) {
        popUpTo(0) { inclusive = true }
        launchSingleTop = true
    }
}

@Composable
fun ShoutRoot(container: AppContainer) {
    val session by container.session.session.collectAsStateWithLifecycle()
    val toaster = remember { Toaster() }

    ShoutTheme {
        CompositionLocalProvider(LocalContainer provides container, LocalToaster provides toaster) {
            Box(Modifier.fillMaxSize().background(Tokens.bg)) {
                val s = session
                if (s == null) {
                    CircularProgressIndicator(Modifier.align(Alignment.Center), color = Tokens.accent)
                } else {
                    ShoutNav(container, startSignedIn = s.signedIn)
                }
                toaster.Host()
            }
        }
    }
}

@Composable
private fun ShoutNav(container: AppContainer, startSignedIn: Boolean) {
    val nav = rememberNavController()
    // Fixed for the life of this graph: changing NavHost's startDestination would reset the back stack.
    val startRoute = remember { if (startSignedIn) Routes.TODAY else Routes.WELCOME }
    val session by container.session.session.collectAsStateWithLifecycle()
    val signedIn = session?.signedIn == true
    val link by container.deepLink.collectAsStateWithLifecycle()
    var joinCode by remember { mutableStateOf<String?>(null) }
    var joining by remember { mutableStateOf(false) }
    var joinError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    // Signed out from anywhere (Profile → Sign out) → back to Welcome.
    LaunchedEffect(signedIn) {
        if (!signedIn && nav.currentDestination?.route != Routes.WELCOME && nav.currentDestination != null) {
            container.hub.closeAll()
            nav.resetTo(Routes.WELCOME)
        }
    }

    // Deep links and notification taps, once signed in.
    LaunchedEffect(link, signedIn) {
        val l = link ?: return@LaunchedEffect
        if (!signedIn) return@LaunchedEffect
        // Mid-onboarding, the Welcome screen's own Join step handles invite links.
        if (l is DeepLink.Join && nav.currentDestination?.route == Routes.WELCOME) return@LaunchedEffect
        container.deepLink.value = null
        when (l) {
            is DeepLink.OpenSpace -> {
                if (nav.currentDestination?.route in setOf(Routes.WELCOME, Routes.START)) nav.resetTo(Routes.TODAY)
                if (l.sid != null) nav.navigate(Routes.space(l.gid, l.sid)) else nav.navigate(Routes.group(l.gid))
            }
            is DeepLink.Join -> if (l.code.length >= 4) {
                joinError = null
                joinCode = l.code
            }
        }
    }

    NavHost(nav, startDestination = startRoute) {
        composable(Routes.WELCOME) {
            WelcomeScreen(
                registered = false,
                onOpenGroup = { gid -> nav.resetTo(Routes.TODAY); nav.navigate(Routes.group(gid)) },
                onDone = { nav.resetTo(Routes.TODAY) },
                onBack = null,
            )
        }
        composable(Routes.START) {
            WelcomeScreen(
                registered = true,
                onOpenGroup = { gid -> nav.popBackStack(); nav.navigate(Routes.group(gid)) },
                onDone = { nav.popBackStack() },
                onBack = { nav.popBackStack() },
            )
        }
        composable(Routes.TODAY) {
            TodayScreen(
                onOpenGroup = { nav.navigate(Routes.group(it)) },
                onOpenSpace = { gid, sid -> nav.navigate(Routes.space(gid, sid)) },
                onProfile = { nav.navigate(Routes.PROFILE) },
                onNewGroup = { nav.navigate(Routes.START) },
            )
        }
        composable(Routes.PROFILE) {
            ProfileScreen(onBack = { nav.popBackStack() })
        }
        composable("group/{gid}", arguments = listOf(navArgument("gid") { type = NavType.StringType })) { e ->
            val gid = e.arguments?.getString("gid").orEmpty()
            GroupScreen(
                gid = gid,
                onBack = { if (!nav.popBackStack()) nav.resetTo(Routes.TODAY) },
                onInfo = { nav.navigate(Routes.groupInfo(gid)) },
                onOpenSpace = { sid -> nav.navigate(Routes.space(gid, sid)) },
                onOpenMedia = { url, type -> nav.navigate(Routes.media(url, type)) },
            )
        }
        composable("group/{gid}/info", arguments = listOf(navArgument("gid") { type = NavType.StringType })) { e ->
            val gid = e.arguments?.getString("gid").orEmpty()
            GroupInfoScreen(
                gid = gid,
                onBack = { nav.popBackStack() },
                onLeft = { nav.resetTo(Routes.TODAY) },
                onAgent = { nav.navigate(Routes.agentSettings(gid)) },
            )
        }
        composable("group/{gid}/agent", arguments = listOf(navArgument("gid") { type = NavType.StringType })) { e ->
            AgentSettingsScreen(
                gid = e.arguments?.getString("gid").orEmpty(),
                onBack = { nav.popBackStack() },
            )
        }
        composable(
            "space/{gid}/{sid}",
            arguments = listOf(navArgument("gid") { type = NavType.StringType }, navArgument("sid") { type = NavType.StringType }),
        ) { e ->
            val gid = e.arguments?.getString("gid").orEmpty()
            val sid = e.arguments?.getString("sid").orEmpty()
            SpaceScreen(
                gid = gid, sid = sid,
                onBack = { if (!nav.popBackStack()) nav.resetTo(Routes.TODAY) },
                onOpenSpace = { other -> nav.navigate(Routes.space(gid, other)) { popUpTo(Routes.space(gid, sid)) { inclusive = true } } },
                onAgent = { nav.navigate(Routes.agent(gid, sid)) },
                onOpenMedia = { url, type -> nav.navigate(Routes.media(url, type)) },
            )
        }
        composable(
            "agent/{gid}/{sid}",
            arguments = listOf(navArgument("gid") { type = NavType.StringType }, navArgument("sid") { type = NavType.StringType }),
        ) { e ->
            AgentScreen(
                gid = e.arguments?.getString("gid").orEmpty(),
                sid = e.arguments?.getString("sid").orEmpty(),
                onBack = { nav.popBackStack() },
            )
        }
        composable(
            "media?url={url}&type={type}",
            arguments = listOf(
                navArgument("url") { type = NavType.StringType; defaultValue = "" },
                navArgument("type") { type = NavType.StringType; defaultValue = "image" },
            ),
        ) { e ->
            MediaViewerScreen(
                url = e.arguments?.getString("url").orEmpty(),
                type = e.arguments?.getString("type") ?: "image",
                onBack = { nav.popBackStack() },
            )
        }
    }

    val code = joinCode
    if (code != null) {
        AlertDialog(
            onDismissRequest = { if (!joining) joinCode = null },
            title = { Text("Join a group?") },
            text = { Text(joinError ?: "You've been invited with code $code.") },
            confirmButton = {
                TextButton(enabled = !joining, onClick = {
                    joining = true
                    scope.launch {
                        runCatching { container.api.joinGroup(code) }
                            .onSuccess { g ->
                                joinCode = null
                                nav.resetTo(Routes.TODAY)
                                nav.navigate(Routes.group(g.id))
                            }
                            .onFailure { joinError = it.message }
                        joining = false
                    }
                }) { Text(if (joining) "Joining…" else "Join") }
            },
            dismissButton = { TextButton(enabled = !joining, onClick = { joinCode = null }) { Text("Not now") } },
        )
    }
}
