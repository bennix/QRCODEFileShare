package fudan.minis.opticalfiletransfer.sender

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.StopCircle
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import fudan.minis.opticalfiletransfer.ui.formatBytes

@Composable
fun SendScreen(viewModel: SendViewModel, modifier: Modifier = Modifier) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        uri?.let(viewModel::selectFile)
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(Color(0xFFEAF3FF), MaterialTheme.colorScheme.background)
                )
            )
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 22.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Text("光传", color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
        Text("把文件交给\n附近的屏幕", fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.Bold)
        Text("二维码只负责连接，文件通过局域网或蓝牙直达。", color = Color(0xFF5B6474))

        Card(
            shape = RoundedCornerShape(26.dp),
            colors = CardDefaults.cardColors(containerColor = Color.White)
        ) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(18.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .clip(RoundedCornerShape(15.dp))
                            .background(Color(0xFFE8F1FF)),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(Icons.Outlined.Description, null, tint = MaterialTheme.colorScheme.primary)
                    }
                    Spacer(Modifier.size(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(state.fileName ?: "尚未选择文件", fontWeight = FontWeight.SemiBold)
                        Text(
                            if (state.fileName == null) "支持任意文件类型" else formatBytes(state.fileSize.toLong()),
                            color = Color(0xFF6D7480),
                            fontSize = 13.sp
                        )
                    }
                }
                FilledTonalButton(
                    onClick = { picker.launch("*/*") },
                    enabled = !state.isHosting && !state.isLoading,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Outlined.UploadFile, null)
                    Spacer(Modifier.size(8.dp))
                    Text(if (state.fileName == null) "选择文件" else "更换文件")
                }
            }
        }

        state.qrBitmap?.let { bitmap ->
            Card(
                shape = RoundedCornerShape(30.dp),
                colors = CardDefaults.cardColors(containerColor = Color.White)
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Text("扫描连接", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    Image(
                        bitmap = bitmap.asImageBitmap(),
                        contentDescription = "传输连接二维码",
                        modifier = Modifier.fillMaxWidth().aspectRatio(1f)
                    )
                    Text(
                        "会话 ${state.sessionCode}",
                        fontWeight = FontWeight.Medium,
                        color = MaterialTheme.colorScheme.primary
                    )
                    if (state.endpoint.isNotEmpty()) Text(state.endpoint, fontSize = 12.sp, color = Color.Gray)
                    Text(
                        "本机 Wi-Fi：${state.localSSID ?: "未读取（将使用蓝牙）"}",
                        fontSize = 12.sp,
                        color = Color.Gray
                    )
                }
            }
        }

        Card(
            shape = RoundedCornerShape(22.dp),
            colors = CardDefaults.cardColors(containerColor = Color(0xFFFDFEFF))
        ) {
            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(state.status, modifier = Modifier.weight(1f), fontWeight = FontWeight.Medium)
                    if (state.channel.isNotEmpty()) Text(state.channel, color = MaterialTheme.colorScheme.primary, fontSize = 12.sp)
                }
                if (state.progress > 0.0) {
                    LinearProgressIndicator(
                        progress = { state.progress.toFloat() },
                        modifier = Modifier.fillMaxWidth().height(7.dp).clip(RoundedCornerShape(7.dp))
                    )
                    Text("${(state.progress * 100).toInt()}%", fontSize = 12.sp, color = Color.Gray)
                }
                Text("本机 SSID：${state.localSSID ?: "未读取"}", fontSize = 12.sp, color = Color.Gray)
                Text("对端 SSID：${state.remoteSSID ?: "等待对端连接"}", fontSize = 12.sp, color = Color.Gray)
                Text("SSID 核验：${state.ssidMatchText}", fontSize = 12.sp, color = Color.Gray)
                state.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        }

        if (state.isHosting) {
            FilledTonalButton(onClick = viewModel::stop, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Outlined.StopCircle, null)
                Spacer(Modifier.size(8.dp))
                Text("停止发送")
            }
        } else {
            Button(
                onClick = viewModel::start,
                enabled = state.fileName != null && !state.isLoading,
                modifier = Modifier.fillMaxWidth().height(54.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF1769D1))
            ) {
                Text("开始发送", fontWeight = FontWeight.Bold)
            }
        }
        Spacer(Modifier.height(8.dp))
    }
}
