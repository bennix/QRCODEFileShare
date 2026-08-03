package fudan.minis.opticalfiletransfer.receiver

import android.content.Intent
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
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import fudan.minis.opticalfiletransfer.ui.formatBytes
import java.io.File

@Composable
fun ReceiveScreen(viewModel: ReceiveViewModel, modifier: Modifier = Modifier) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = androidx.compose.ui.platform.LocalContext.current
    var confirmDelete by remember { mutableStateOf(false) }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("删除全部接收文件？") },
            text = { Text("将删除应用内保存的 ${state.receivedFileCount} 个文件，无法撤销。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    viewModel.deleteAll()
                }) { Text("全部删除") }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("取消") } }
        )
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(Color(0xFFEAF8F3), MaterialTheme.colorScheme.background)
                )
            )
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 22.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Text("接收站", color = Color(0xFF087A59), fontWeight = FontWeight.Bold)
        Text("对准二维码\n文件随即抵达", fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.Bold)
        Text("同一网络优先走局域网；没有网络时自动尝试蓝牙。", color = Color(0xFF5B6474))

        if (state.isScanning) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(0.84f)
                    .clip(RoundedCornerShape(30.dp))
                    .background(Color.Black)
            ) {
                CameraQrScanner(onCode = viewModel::onQrCode, modifier = Modifier.fillMaxSize())
                Text(
                    "将二维码保持在框内",
                    modifier = Modifier.align(Alignment.BottomCenter).padding(18.dp),
                    color = Color.White,
                    fontWeight = FontWeight.SemiBold
                )
            }
            state.rejectReason?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            FilledTonalButton(onClick = viewModel::stopScanning, modifier = Modifier.fillMaxWidth()) {
                Text("停止扫描")
            }
        } else if (!state.isConnecting && !state.isComplete) {
            Button(
                onClick = viewModel::startScanning,
                modifier = Modifier.fillMaxWidth().height(58.dp)
            ) {
                Icon(Icons.Outlined.CameraAlt, null)
                Spacer(Modifier.size(9.dp))
                Text("扫描发送二维码", fontWeight = FontWeight.Bold)
            }
        }

        Card(
            shape = RoundedCornerShape(24.dp),
            colors = CardDefaults.cardColors(containerColor = Color.White)
        ) {
            Column(
                Modifier.fillMaxWidth().padding(18.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(state.phase, fontWeight = FontWeight.Bold)
                    state.sessionCode?.let {
                        Text(it, color = Color(0xFF087A59), fontSize = 12.sp)
                    }
                }
                Text(state.status, color = Color(0xFF4F5868))
                Text("本机 SSID：${state.localSSID ?: "未读取"}", color = Color(0xFF687168), fontSize = 12.sp)
                Text("对端 SSID：${state.remoteSSID ?: "等待扫码"}", color = Color(0xFF687168), fontSize = 12.sp)
                Text("SSID 核验：${state.ssidMatchText}", color = Color(0xFF687168), fontSize = 12.sp)
                if (state.isConnecting || state.progress > 0.0) {
                    LinearProgressIndicator(
                        progress = { state.progress.toFloat() },
                        modifier = Modifier.fillMaxWidth().height(7.dp).clip(RoundedCornerShape(8.dp)),
                        color = Color(0xFF087A59)
                    )
                }
                state.error?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
            }
        }

        state.savedFile?.let { file ->
            Card(
                shape = RoundedCornerShape(24.dp),
                colors = CardDefaults.cardColors(containerColor = Color(0xFFE9F8F2))
            ) {
                Column(
                    Modifier.fillMaxWidth().padding(18.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Text("接收完成", color = Color(0xFF087A59), fontWeight = FontWeight.Bold)
                    Text(file.name, fontWeight = FontWeight.SemiBold, fontSize = 18.sp)
                    Text(formatBytes(state.savedByteCount.toLong()), color = Color(0xFF5F6A65))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        FilledTonalButton(
                            onClick = { launchFileIntent(context, file, false) },
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Outlined.FolderOpen, null)
                            Spacer(Modifier.size(6.dp))
                            Text("打开")
                        }
                        FilledTonalButton(
                            onClick = { launchFileIntent(context, file, true) },
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Outlined.Share, null)
                            Spacer(Modifier.size(6.dp))
                            Text("分享")
                        }
                    }
                }
            }
        }

        if (state.isComplete || state.isConnecting) {
            OutlinedButton(onClick = viewModel::reset, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Outlined.Refresh, null)
                Spacer(Modifier.size(8.dp))
                Text("重新接收")
            }
        }

        OutlinedButton(
            onClick = { confirmDelete = true },
            enabled = state.receivedFileCount > 0,
            modifier = Modifier.fillMaxWidth()
        ) {
            Icon(Icons.Outlined.DeleteSweep, null)
            Spacer(Modifier.size(8.dp))
            Text("删除全部接收文件（${state.receivedFileCount}）")
        }
        Spacer(Modifier.height(8.dp))
    }
}

private fun launchFileIntent(context: android.content.Context, file: File, share: Boolean) {
    val uri = FileProvider.getUriForFile(
        context,
        "${context.packageName}.files",
        file
    )
    val mime = context.contentResolver.getType(uri) ?: "*/*"
    val intent = if (share) {
        Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
        }
    } else {
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
        }
    }.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(
        if (share) Intent.createChooser(intent, "分享文件") else intent
    )
}
