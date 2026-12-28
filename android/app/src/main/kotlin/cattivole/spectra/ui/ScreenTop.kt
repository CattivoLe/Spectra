package cattivole.spectra.ui

import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.animateTo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.TopAppBarState
import androidx.compose.material3.rememberTopAppBarState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** A run the screen has not shown yet. [now] is the number of the run that is on, 0 when none is. */
fun beginsRun(seen: Int, now: Int): Boolean = now != 0 && now != seen

/** Where a screen is scrolled to, and the way back up to the progress of what was started from further down. */
@OptIn(ExperimentalMaterial3Api::class)
class ScreenTop(val list: LazyListState, val bar: TopAppBarState, private val scope: CoroutineScope) {
    fun raise() {
        scope.launch { show() }
    }

    suspend fun show() = coroutineScope {
        // Scrolling by code does not reach the title, which would stay collapsed.
        launch { AnimationState(bar.heightOffset).animateTo(0f) { bar.heightOffset = value } }
        list.animateScrollToItem(0)
        bar.contentOffset = 0f
    }
}

/**
 * Goes up once for each new [run], also one started on another screen that led back here. Give it only runs a person
 * starts: a scan that begins by itself must not take the list from under a reader. For those call [ScreenTop.raise]
 * from the button.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun rememberScreenTop(run: Int = 0): ScreenTop {
    val list = rememberLazyListState()
    val bar = rememberTopAppBarState()
    val scope = rememberCoroutineScope()
    val top = remember(list, bar, scope) { ScreenTop(list, bar, scope) }
    // Kept while the screen is behind another one: a run already shown does not pull the list again on the way back.
    var seen by rememberSaveable { mutableIntStateOf(run) }
    LaunchedEffect(run) {
        val begins = beginsRun(seen, run)
        seen = run
        if (begins) top.show()
    }
    return top
}
