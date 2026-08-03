package fudan.minis.opticalfiletransfer

import android.Manifest
import android.os.Bundle
import android.os.Build
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.QrCode
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.viewmodel.compose.viewModel
import fudan.minis.opticalfiletransfer.receiver.ReceiveScreen
import fudan.minis.opticalfiletransfer.receiver.ReceiveViewModel
import fudan.minis.opticalfiletransfer.sender.SendScreen
import fudan.minis.opticalfiletransfer.sender.SendViewModel
import fudan.minis.opticalfiletransfer.ui.theme.OpticalFileTransferTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            OpticalFileTransferTheme {
                AppRoot()
            }
        }
    }
}

@Composable
private fun AppRoot() {
    val context = LocalContext.current
    var permissionRevision by remember { mutableIntStateOf(0) }
    val requiredPermissions = remember { requiredRuntimePermissions() }
    val launcher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {
        permissionRevision += 1
    }
    val missingPermissions = requiredPermissions.filter {
        ContextCompat.checkSelfPermission(context, it) != android.content.pm.PackageManager.PERMISSION_GRANTED
    }
    if (missingPermissions.isNotEmpty()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(MaterialTheme.colorScheme.background)
                .padding(28.dp)
        ) {
            Text("需要连接与扫码权限", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
            Text(
                "相机用于扫描二维码；附近设备与位置信息只用于读取当前 Wi-Fi 名称及蓝牙备用传输。文件只在设备之间直传。",
                modifier = Modifier.padding(vertical = 16.dp)
            )
            Button(onClick = { launcher.launch(missingPermissions.toTypedArray()) }) {
                Text("允许扫码、Wi-Fi 与蓝牙")
            }
            Text(
                "若已永久拒绝，请在系统设置中为“光传文件”开启权限。",
                modifier = Modifier.padding(top = 12.dp),
                color = MaterialTheme.colorScheme.error
            )
        }
        return
    }

    @Suppress("UNUSED_VARIABLE")
    val permissionRefresh = permissionRevision
    var selected by remember { mutableIntStateOf(0) }
    val sendViewModel: SendViewModel = viewModel()
    val receiveViewModel: ReceiveViewModel = viewModel()
    LaunchedEffect(selected) {
        if (selected == 0) receiveViewModel.reset() else sendViewModel.stop()
    }
    Scaffold(
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = selected == 0,
                    onClick = { selected = 0 },
                    icon = { Icon(Icons.Outlined.QrCode, contentDescription = null) },
                    label = { Text("发送") }
                )
                NavigationBarItem(
                    selected = selected == 1,
                    onClick = { selected = 1 },
                    icon = { Icon(Icons.Outlined.CameraAlt, contentDescription = null) },
                    label = { Text("接收") }
                )
            }
        }
    ) { padding ->
        if (selected == 0) {
            SendScreen(sendViewModel, Modifier.padding(padding))
        } else {
            ReceiveScreen(receiveViewModel, Modifier.padding(padding))
        }
    }
}

private fun requiredRuntimePermissions(): List<String> = buildList {
    add(Manifest.permission.CAMERA)
    add(Manifest.permission.ACCESS_FINE_LOCATION)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        add(Manifest.permission.BLUETOOTH_SCAN)
        add(Manifest.permission.BLUETOOTH_CONNECT)
        add(Manifest.permission.BLUETOOTH_ADVERTISE)
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        add(Manifest.permission.NEARBY_WIFI_DEVICES)
    }
}
