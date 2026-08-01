package fudan.minis.opticalfiletransfer.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val ClearColorScheme = lightColorScheme(
    primary = Color(0xFF1769D1),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE8F1FF),
    onPrimaryContainer = Color(0xFF172033),
    secondary = Color(0xFF087A59),
    background = Color(0xFFF5F7FB),
    onBackground = Color(0xFF172033),
    surface = Color.White,
    onSurface = Color(0xFF172033),
    error = Color(0xFFBA1A1A)
)

@Composable
fun OpticalFileTransferTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = ClearColorScheme,
        content = content
    )
}
