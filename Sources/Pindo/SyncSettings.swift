import SwiftUI

struct SyncSettings: View {
    @Environment(\.pindoLocalization) private var l10n
    @ObservedObject var controller: CloudSyncController
    @State private var endpoint=""
    @State private var bootstrapSecret=""
    @State private var pairing=""
    @State private var confirmDisconnect=false
    @State private var showCreate=false
    @State private var showDevices=false
    @State private var deviceNameDraft=""
    @State private var deviceToDelete:V3Device?
    var body: some View {
        VStack(alignment:.leading,spacing:16){
            Label("Cloudflare",systemImage:"lock.icloud").font(.headline)
            Text(l10n("待办、分组和备注在本机加密后同步。恢复密钥只保存在设备上。"))
                .foregroundStyle(.secondary)
            GroupBox{
                VStack(alignment:.leading,spacing:10){
                    HStack{if controller.isSyncing{ProgressView().controlSize(.small)};Text(l10n(controller.status))}
                    if let date=controller.lastSyncDate{LabeledContent(l10n("最近同步")){Text(date,format:.dateTime.month().day().hour().minute())}}
                    if controller.isConfigured{
                        Text(controller.endpoint).font(.caption).textSelection(.enabled)
                        HStack{
                            Button(l10n("立即同步")){controller.syncNow()}.disabled(controller.isSyncing)
                            Button(l10n("配对另一台设备")){controller.createInvitation()}.disabled(controller.isSyncing)
                            Button(l10n("管理设备")){showDevices.toggle();if showDevices{controller.loadDevices()}}.disabled(controller.isSyncing)
                        }
                        Button(l10n("停用云同步")){confirmDisconnect=true}
                    }else{
                        Text(l10n("停用时仍保留本机资料、恢复信息和待上传修改。"))
                        if controller.currentDeviceID != nil {
                            Button(l10n("重新连接已保存的资料库")){controller.reconnect()}
                        }
                    }
                    if controller.hasPendingConnection{Button(l10n("继续未完成的连接")){controller.resumePending()}.disabled(controller.isSyncing)}
                    if controller.canMigrateKeychainConnection {
                        Button(l10n("从钥匙串迁移旧版连接")) { controller.migrateKeychainConnection() }
                            .disabled(controller.isSyncing)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(6)
            }
            GroupBox(l10n("本机设备名称")){
                VStack(alignment:.leading,spacing:10){
                    TextField(l10n("设备名称"),text:$deviceNameDraft).disabled(!controller.canEditDeviceName || controller.isSyncing)
                    Button(l10n("保存设备名称")){controller.saveDeviceName(deviceNameDraft)}.disabled(!controller.canEditDeviceName || controller.isSyncing)
                    Text(l10n(controller.canEditDeviceName ? "名称会显示在其他已配对设备的设备列表中。" : "继续同步后可修改设备名称"))
                }.padding(6)
            }
            if let invitation=controller.invitation{
                GroupBox(l10n("配对信息")){
                    VStack(alignment:.leading,spacing:10){
                        Text(l10n("此信息包含恢复密钥。请通过安全通道交给另一台设备，配对凭据十分钟内有效且只能使用一次。"))
                        SecureField(l10n("配对信息"),text:.constant(invitation))
                        Button(l10n("复制配对信息")){controller.copyInvitation()}
                    }.padding(6)
                }
            }
            if showDevices{
                GroupBox(l10n("管理设备")){
                    VStack(alignment:.leading,spacing:10){
                        ForEach(controller.deviceList){device in
                            HStack{
                                Text(device.name.isEmpty ? l10n("未命名设备") : device.name)
                                if device.id == controller.currentDeviceID {Text(l10n("此设备")).foregroundStyle(.secondary)}
                                Spacer()
                                if device.id != controller.currentDeviceID{
                                    Button(l10n("删除这个设备"),role:.destructive){deviceToDelete=device}.disabled(controller.isSyncing || !controller.isConfigured)
                                }
                            }
                        }
                        Button(l10n("刷新设备列表")){controller.loadDevices()}.disabled(controller.isSyncing)
                        Button(l10n("轮换本机访问令牌")){controller.rotateToken()}.disabled(controller.isSyncing)
                        Text(l10n("删除后将清除服务器上的设备信息，保留共享事项和对方本机资料。当前设备不能删除。"))
                    }.padding(6)
                }
            }
            GroupBox(l10n("加入已有资料库")){
                VStack(alignment:.leading,spacing:10){
                    SecureField(l10n("粘贴另一台设备的配对信息"),text:$pairing)
                    Button(l10n("配对并合并本机资料")){controller.join(invitation:pairing);pairing=""}.disabled(pairing.isEmpty||controller.isSyncing)
                    Text(l10n("切换资料库会保留各库自己的本机副本和离线历史。"))
                }.padding(6)
            }
            DisclosureGroup(l10n("首次初始化自己的服务"),isExpanded:$showCreate){
                VStack(alignment:.leading,spacing:10){
                    TextField(l10n("服务地址"),text:$endpoint,prompt:Text("https://example.com"))
                    SecureField(l10n("部署者初始化密钥"),text:$bootstrapSecret)
                    Button(l10n("初始化并连接")){controller.create(endpoint:endpoint,bootstrapSecret:bootstrapSecret);bootstrapSecret=""}.disabled(bootstrapSecret.isEmpty||controller.isSyncing)
                    Text(l10n("服务只允许初始化一次。之后的设备通过已有设备配对，不需要部署者密钥。"))
                }.padding(.top,8)
            }
            if let error=controller.errorMessage{Text(error).foregroundStyle(.red).textSelection(.enabled)}
        }.font(.system(size:12))
            .onAppear{if deviceNameDraft.isEmpty{deviceNameDraft=controller.deviceName}}
            .onChange(of:controller.deviceName){old,new in if deviceNameDraft.isEmpty || deviceNameDraft==old{deviceNameDraft=new}}
            .alert(l10n("停用云同步？"),isPresented:$confirmDisconnect){
                Button(l10n("取消"),role:.cancel){}
                Button(l10n("停用云同步"),role:.destructive){controller.disconnect()}
            }message:{Text(l10n("本机资料、恢复信息和离线修改会保留，之后可以继续连接。"))}
            .alert(l10n("删除这个设备？"),isPresented:Binding(get:{deviceToDelete != nil},set:{if !$0{deviceToDelete=nil}}),presenting:deviceToDelete){device in
                Button(l10n("取消"),role:.cancel){deviceToDelete=nil}
                Button(l10n("删除这个设备"),role:.destructive){controller.deleteDevice(device.id);deviceToDelete=nil}.disabled(controller.isSyncing || !controller.isConfigured)
            }message:{device in
                Text(device.name+"\n\n"+l10n("将永久删除该设备的云端登记、访问凭据、配对信息和同步租约。共享事项和对方本机资料会保留，再次连接需要重新配对。"))
            }
    }
}
