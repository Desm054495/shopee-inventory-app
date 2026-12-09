import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ink = Color(0xFF1D2B29);
const brand = Color(0xFF246B5E);
const csvHeaders = ['商品編號','品名','型號','關鍵詞','廠牌','庫存位置','庫存數量','採購價','售價','最低售價','條碼','備註'];

void main() => runApp(const WorkbenchApp());

class WorkbenchApp extends StatelessWidget {
  const WorkbenchApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Windows 商品作業台', debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: brand), scaffoldBackgroundColor: const Color(0xFFF4F7F6), useMaterial3: true),
    home: const Gate(),
  );
}

class LocalAccounts {
  static const _secure = FlutterSecureStorage();
  static const _key = 'workbench_accounts_v1';
  static Future<Map<String, dynamic>> read() async {
    final raw = await _secure.read(key: _key);
    if (raw == null) return {};
    try { return Map<String,dynamic>.from(jsonDecode(raw) as Map); } catch (_) { return {}; }
  }
  static Future<void> write(Map<String,dynamic> users) => _secure.write(key: _key, value: jsonEncode(users));
  static Uint8List _derive(String password, List<int> salt) {
    final key = utf8.encode(password);
    var u = Hmac(sha256, key).convert([...salt,0,0,0,1]).bytes;
    final out = List<int>.from(u);
    for (var i=1;i<18000;i++) { u=Hmac(sha256,key).convert(u).bytes; for(var j=0;j<out.length;j++) out[j]^=u[j]; }
    return Uint8List.fromList(out);
  }
  static Map<String,String> hash(String password) {
    final r=Random.secure(); final salt=List<int>.generate(16,(_)=>r.nextInt(256));
    return {'salt':base64Encode(salt),'hash':base64Encode(_derive(password,salt))};
  }
  static bool verify(String password, Map user) {
    try { return base64Encode(_derive(password,base64Decode('${user['salt']}'))) == user['hash']; } catch (_) { return false; }
  }
}

class Gate extends StatefulWidget { const Gate({super.key}); @override State<Gate> createState()=>_GateState(); }
class _GateState extends State<Gate> {
  Map<String,dynamic> users={}; bool loading=true; String error=''; final user=TextEditingController(); final pass=TextEditingController(); final name=TextEditingController(); bool setup=false;
  @override void initState(){ super.initState(); _load(); }
  Future<void> _load() async { users=await LocalAccounts.read(); if(mounted)setState(()=>loading=false); }
  Future<void> _submit() async {
    final id=user.text.trim().toLowerCase(); final password=pass.text;
    if(users.isEmpty){
      if(name.text.trim().isEmpty||password.length<10){setState(()=>error='首次設定管理員，請填姓名並使用至少 10 字元密碼。');return;}
      users[id]={'name':name.text.trim(),'role':'admin','enabled':true,...LocalAccounts.hash(password)}; await LocalAccounts.write(users); _open(id); return;
    }
    final record=users[id];
    if(record is! Map || record['enabled']!=true || !LocalAccounts.verify(password,record)){setState(()=>error='帳號或密碼不正確，或帳號已停用。');return;}
    _open(id);
  }
  void _open(String id){Navigator.of(context).pushReplacement(MaterialPageRoute(builder:(_)=>Home(accountId:id,account:Map<String,dynamic>.from(users[id] as Map))));}
  @override Widget build(BuildContext context){
    if(loading)return const Scaffold(body:Center(child:CircularProgressIndicator())); setup=users.isEmpty;
    return Scaffold(body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:440),child:Card(child:Padding(padding:const EdgeInsets.all(32),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Icon(Icons.inventory_2_outlined,size:48,color:brand),const SizedBox(height:12),Text(setup?'建立本機管理員':'登入商品作業台',textAlign:TextAlign.center,style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:8),
      const Text('獨立 Windows 桌面程式 · 帳號資料保存在此 Windows 使用者的安全儲存區',textAlign:TextAlign.center),const SizedBox(height:24),
      if(setup)TextField(controller:name,decoration:const InputDecoration(labelText:'管理員姓名',border:OutlineInputBorder())),if(setup)const SizedBox(height:12),
      TextField(controller:user,decoration:const InputDecoration(labelText:'帳號（Email）',border:OutlineInputBorder())),const SizedBox(height:12),
      TextField(controller:pass,obscureText:true,decoration:const InputDecoration(labelText:'密碼',border:OutlineInputBorder()),onSubmitted:(_)=>_submit()),
      if(error.isNotEmpty)Padding(padding:const EdgeInsets.only(top:12),child:Text(error,style:const TextStyle(color:Colors.red))),const SizedBox(height:18),
      FilledButton(onPressed:_submit,child:Text(setup?'建立管理員並登入':'登入')),
      if(setup)const Padding(padding:EdgeInsets.only(top:12),child:Text('僅供本機試用：首次啟動者會成為本機管理員；尚未連接中央授權服務。',style:TextStyle(fontSize:12,color:Colors.deepOrange),textAlign:TextAlign.center)),
    ]))))));
  }
}

class Product {
  Product(this.values);
  final Map<String,String> values;
  String get code=>values['商品編號']??'';
  String get name=>values['品名']??'';
  String get barcode=>values['條碼']??'';
  String get display=>name.isEmpty?code:name;
  String get(String key)=>values[key]??'';
  List<String> row()=>csvHeaders.map((h)=>get(h)).toList();
  static Product fromRow(List<dynamic> row, Map<int,String> col){final m=<String,String>{};for(final e in col.entries){if(e.key<row.length)m[e.value]='${row[e.key]??''}'.trim();}return Product(m);}
}

class Home extends StatefulWidget { const Home({super.key,required this.accountId,required this.account}); final String accountId; final Map<String,dynamic> account; @override State<Home> createState()=>_HomeState(); }
class _HomeState extends State<Home>{
  int page=0; bool busy=false; String notice='尚未載入商品檔；可先匯入 CSV 商品清單。'; List<Product> products=[]; final selected=<String>{}; final search=TextEditingController(); final storage=const FlutterSecureStorage();
  @override void initState(){super.initState();_loadLocal();}
  Future<void> _loadLocal()async{final p=await SharedPreferences.getInstance();final raw=p.getString('workbench_products_v1');if(raw!=null){try{products=(jsonDecode(raw) as List).map((e)=>Product(Map<String,String>.from(e))).toList();}catch(_){}}if(mounted)setState((){});}
  Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('workbench_products_v1',jsonEncode(products.map((e)=>e.values).toList()));}
  void msg(String text){if(!mounted)return;setState(()=>notice=text);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(text),duration:const Duration(seconds:3)));}
  Future<void> _import()async{final result=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['csv'],withData:true);if(result==null||result.files.single.bytes==null)return;try{final rows=const CsvCodec().decode(utf8.decode(result.files.single.bytes!,allowMalformed:true));if(rows.isEmpty)throw const FormatException('檔案沒有資料列');final headers=rows.first.map((e)=>'$e'.trim()).toList();final col=<int,String>{};for(var i=0;i<headers.length;i++){final h=headers[i];if(csvHeaders.contains(h))col[i]=h;else{const aliases={'code':'商品編號','name':'品名','model':'型號','keywords':'關鍵詞','brand':'廠牌','location':'庫存位置','systemQty':'庫存數量','cost':'採購價','price':'售價','minPrice':'最低售價','barcodes':'條碼','note':'備註'};if(aliases.containsKey(h))col[i]=aliases[h]!;}}if(!col.containsValue('商品編號')||!col.containsValue('品名'))throw const FormatException('CSV 至少要有「商品編號」與「品名」欄');final imported=rows.skip(1).where((r)=>r.any((v)=>'$v'.trim().isNotEmpty)).map((r)=>Product.fromRow(r,col)).toList();setState(()=>products=imported);selected.clear();await _save();msg('已匯入 ${imported.length} 筆商品；資料保存在此 Windows 使用者設定檔。');}catch(e){msg('匯入失敗：$e');}}
  Future<void> _export()async{if(products.isEmpty){msg('沒有可匯出的商品');return;}final path=await FilePicker.platform.saveFile(dialogTitle:'匯出商品 CSV',fileName:'商品主檔.csv',type:FileType.custom,allowedExtensions:['csv']);if(path==null)return;final data=const CsvCodec().encode([csvHeaders,...products.map((e)=>e.row())]);await FilePicker.platform.saveFile(fileName:path.split(RegExp(r'[/\\]')).last,bytes:Uint8List.fromList([0xEF,0xBB,0xBF,...utf8.encode(data)]));msg('商品 CSV 已匯出。');}
  Future<void> _batchEdit()async{if(selected.isEmpty){msg('請先勾選要批次修改的商品');return;}String field=csvHeaders[5];final value=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text('批次修改 ${selected.length} 筆'),content:Column(mainAxisSize:MainAxisSize.min,children:[DropdownButtonFormField<String>(value:field,items:csvHeaders.map((e)=>DropdownMenuItem(value:e,child:Text(e))).toList(),onChanged:(v){if(v!=null)field=v;}),TextField(controller:value,decoration:const InputDecoration(labelText:'套用值（留空會清空欄位）'))]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('取消')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('套用'))]));if(ok!=true)return;for(final p in products){if(selected.contains(p.code))p.values[field]=value.text.trim();}await _save();msg('已修改 ${selected.length} 筆商品的「$field」。');}
  Future<void> _draft(Product p)async{String platform='蝦皮';final result=await showDialog<String>(context:context,builder:(c){final body=TextEditingController();return StatefulBuilder(builder:(c,set)=>AlertDialog(title:Text('產生 $platform 文案草稿'),content:SizedBox(width:560,child:Column(mainAxisSize:MainAxisSize.min,children:[DropdownButtonFormField<String>(value:platform,items:['蝦皮','酷澎','露天'].map((e)=>DropdownMenuItem(value:e,child:Text(e))).toList(),onChanged:(v)=>set(()=>platform=v??platform)),const SizedBox(height:12),TextField(controller:body,minLines:8,maxLines:14,decoration:const InputDecoration(labelText:'可編輯草稿',border:OutlineInputBorder()))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('關閉')),FilledButton(onPressed:()=>Navigator.pop(c,body.text),child:const Text('複製文字'))]));});if(result!=null){await Clipboard.setData(ClipboardData(text:result));msg('文案草稿已複製；請人工確認平台規範與商品資訊。'}}
  String _compose(Product p,String platform){final title=p.display;final model=p.get('型號');final keywords=p.get('關鍵詞');final tags=keywords.isEmpty?'': '\n\n關鍵字：$keywords';return '$title${model.isEmpty?'':'｜$model'}\n\n商品特色：\n・${p.get('廠牌').isEmpty?title:p.get('廠牌')}商品\n・規格：${model.isEmpty?'請依實品確認':model}\n・庫存狀態與出貨方式請依賣場設定為準\n\n下單前請確認款式與規格；商品內容以實際收到商品為準。$tags\n\n[$platform 文案草稿，請依平台規範自行校對]';}
  Future<void> _edit(Product p)async{final fields=['品名','型號','關鍵詞','廠牌','庫存位置','庫存數量','採購價','售價','最低售價','條碼','備註'];final ctrls={for(final f in fields)f:TextEditingController(text:p.get(f))};final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text('編輯 ${p.display}'),content:SizedBox(width:520,child:SingleChildScrollView(child:Column(children:fields.map((f)=>TextField(controller:ctrls[f],decoration:InputDecoration(labelText:f))).toList()))),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('取消')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('儲存'))]));if(ok==true){for(final f in fields){p.values[f]=ctrls[f]!.text.trim();}await _save();setState((){});}}
  Future<void> _shipping()async{final text=TextEditingController();final result=await showDialog<String>(context:context,builder:(c)=>AlertDialog(title:const Text('出貨單條碼對點'),content:SizedBox(width:560,child:Column(mainAxisSize:MainAxisSize.min,children:[const Text('目前版本尚未接上截圖 OCR。可先貼上已辨識的出貨單文字，工具會依條碼比對本機商品資料。'),TextField(controller:text,minLines:8,maxLines:14,decoration:const InputDecoration(labelText:'貼上辨識文字',border:OutlineInputBorder()))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('取消')),FilledButton(onPressed:()=>Navigator.pop(c,text.text),child:const Text('整理對點表'))]));if(result==null)return;final codes=RegExp(r'(?<!\d)\d{8,14}(?!\d)').allMatches(result).map((m)=>m.group(0)!).toList();final lines=<String>[];for(final code in codes){final found=products.where((p)=>p.get('條碼').split(RegExp(r'[,，|、;；\s]+')).contains(code)).toList();lines.add('$code\t${found.isEmpty?'未匹配':found.map((e)=>'${e.code} ${e.display}').join('、')}');}final out=lines.isEmpty?'沒有辨識到 8–14 位條碼':lines.join('\n');await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:Text('對點結果（${codes.length} 組條碼）'),content:SelectableText(out),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('關閉')),FilledButton(onPressed:(){Clipboard.setData(ClipboardData(text:out));Navigator.pop(c);},child:const Text('複製清單'))]));}
  Future<void> _imageNote()async{final r=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:true);if(r==null)return;msg('已選取 ${r.files.length} 張照片。去背與平台尺寸規格服務尚未接通，這版不會改動原圖。');}
  Future<void> _accounts()async{final users=await LocalAccounts.read();final email=TextEditingController(),display=TextEditingController(),password=TextEditingController();await showDialog<void>(context:context,builder:(c)=>StatefulBuilder(builder:(c,set)=>AlertDialog(title:const Text('本機帳號管理'),content:SizedBox(width:540,child:Column(mainAxisSize:MainAxisSize.min,children:[...users.entries.map((e)=>ListTile(title:Text('${e.value['name']} · ${e.key}'),subtitle:Text('${e.value['role']=='admin'?'管理員':'操作人員'} · ${e.value['enabled']==true?'啟用':'已停用'}'),trailing:e.key==widget.accountId?const Text('目前登入'):IconButton(icon:Icon(e.value['enabled']==true?Icons.block:Icons.check_circle_outline),tooltip:e.value['enabled']==true?'停用':'重新啟用',onPressed:()async{e.value['enabled']=e.value['enabled']!=true;await LocalAccounts.write(users);set(()=>{});}))),const Divider(),TextField(controller:email,decoration:const InputDecoration(labelText:'新增帳號 Email')),TextField(controller:display,decoration:const InputDecoration(labelText:'姓名')),TextField(controller:password,obscureText:true,decoration:const InputDecoration(labelText:'初始密碼（至少 10 字元）'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('完成')),FilledButton(onPressed:()async{final id=email.text.trim().toLowerCase();if(id.isEmpty||display.text.trim().isEmpty||password.text.length<10||users.containsKey(id)){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('請填妥資料、密碼至少 10 字元，且帳號不可重複。')));return;}users[id]={'name':display.text.trim(),'role':'staff','enabled':true,...LocalAccounts.hash(password.text)};await LocalAccounts.write(users);set(()=>{});email.clear();display.clear();password.clear();},child:const Text('新增操作人員'))]));}
  @override Widget build(BuildContext context){final pages=[_catalog(),_copyPage(),_shippingPage(),_photoPage(),_syncPage()];return Scaffold(body:Row(children:[NavigationRail(extended:true,selectedIndex:page,onDestinationSelected:(v)=>setState(()=>page=v),leading:const Padding(padding:EdgeInsets.all(20),child:Text('商品作業台',style:TextStyle(fontWeight:FontWeight.bold,fontSize:19,color:brand))),destinations:const[NavigationRailDestination(icon:Icon(Icons.inventory_2_outlined),label:Text('商品資料')),NavigationRailDestination(icon:Icon(Icons.edit_note),label:Text('平台文案')),NavigationRailDestination(icon:Icon(Icons.local_shipping_outlined),label:Text('出貨對點')),NavigationRailDestination(icon:Icon(Icons.photo_library_outlined),label:Text('商品照片')),NavigationRailDestination(icon:Icon(Icons.cloud_sync_outlined),label:Text('雲端同步'))],trailing:Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.end,children:[if(widget.account['role']=='admin')IconButton(tooltip:'帳號管理',onPressed:_accounts,icon:const Icon(Icons.manage_accounts_outlined)),IconButton(tooltip:'登出',onPressed:()=>Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder:(_)=>const Gate()),(_)=>false),icon:const Icon(Icons.logout))]))),const VerticalDivider(width:1),Expanded(child:Column(children:[Expanded(child:pages[page]),Container(width:double.infinity,padding:const EdgeInsets.all(10),color:Colors.white,child:Text('${widget.account['name']} · ${widget.account['role']=='admin'?'管理員':'操作人員'}　　$notice',maxLines:2,overflow:TextOverflow.ellipsis))]))]));}
  Widget _catalog(){final q=search.text.trim().toLowerCase();final rows=products.where((p)=>q.isEmpty||p.values.values.any((v)=>v.toLowerCase().contains(q))).toList();return Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Text('商品資料',style:Theme.of(context).textTheme.headlineMedium),const Spacer(),OutlinedButton.icon(onPressed:busy?null:_import,icon:const Icon(Icons.file_open),label:const Text('匯入 CSV')),const SizedBox(width:8),OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.download),label:const Text('匯出 CSV'))]),const SizedBox(height:8),Text('本機商品 ${products.length} 筆 · 勾選 ${selected.length} 筆批次修改'),const SizedBox(height:16),Row(children:[SizedBox(width:360,child:TextField(controller:search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'搜尋品名、編號、型號或條碼',border:OutlineInputBorder()))),const SizedBox(width:8),FilledButton.tonalIcon(onPressed:_batchEdit,icon:const Icon(Icons.edit),label:const Text('批次修改'))]),const SizedBox(height:12),Expanded(child:Card(child:products.isEmpty?const Center(child:Text('匯入商品 CSV 開始使用')):SingleChildScrollView(scrollDirection:Axis.horizontal,child:SingleChildScrollView(child:DataTable(columns:[const DataColumn(label:Text('選取')),for(final h in ['商品編號','品名','型號','庫存位置','庫存數量','採購價','售價','條碼'])DataColumn(label:Text(h))],rows:rows.map((p)=>DataRow(selected:selected.contains(p.code),onSelectChanged:(v)=>setState(()=>v==true?selected.add(p.code):selected.remove(p.code)),cells:[DataCell(Checkbox(value:selected.contains(p.code),onChanged:(v)=>setState(()=>v==true?selected.add(p.code):selected.remove(p.code)))),for(final h in ['商品編號','品名','型號','庫存位置','庫存數量','採購價','售價','條碼'])DataCell(Text(p.get(h),maxLines:1,overflow:TextOverflow.ellipsis),onTap:()=>_edit(p))])).toList()))))]));}
  Widget _copyPage(){final q=search.text.trim().toLowerCase();final rows=products.where((p)=>q.isEmpty||'${p.code} ${p.name} ${p.get('型號')}'.toLowerCase().contains(q)).toList();return Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('平台文案草稿',style:Theme.of(context).textTheme.headlineMedium),const Text('依商品主檔產生可編輯草稿；不會自動發布，請人工核對事實與平台規範。'),const SizedBox(height:16),TextField(controller:search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'搜尋商品',border:OutlineInputBorder())),const SizedBox(height:12),Expanded(child:Card(child:ListView.builder(itemCount:rows.length,itemBuilder:(c,i)=>ListTile(leading:const Icon(Icons.inventory_2_outlined),title:Text(rows[i].display),subtitle:Text('${rows[i].code} · ${rows[i].get('型號')}'),trailing:Wrap(children:['蝦皮','酷澎','露天'].map((platform)=>TextButton(onPressed:()=>_draft(rows[i]),child:Text(platform))).toList())))))]));}
  Widget _shippingPage()=>Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('出貨單對點',style:Theme.of(context).textTheme.headlineMedium),const SizedBox(height:8),const Text('依出貨單上的條碼核對商品主檔，結果可複製成清單。此版本尚未內建截圖 OCR，需先貼上其他工具辨識出的文字。'),const SizedBox(height:20),FilledButton.icon(onPressed:_shipping,icon:const Icon(Icons.document_scanner_outlined),label:const Text('貼上辨識文字並整理')),const SizedBox(height:16),const Card(child:Padding(padding:EdgeInsets.all(20),child:Text('目前可比對 8–14 位數字條碼與本機商品 CSV；自動讀取蝦皮、酷澎或露天出貨單截圖尚未完成。')))]));
  Widget _photoPage()=>Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('商品照片',style:Theme.of(context).textTheme.headlineMedium),const SizedBox(height:8),const Text('選取照片後可確認檔案；目前尚未接上去背模型或平台規格處理服務，因此不會產生或覆寫圖片。'),const SizedBox(height:16),FilledButton.icon(onPressed:_imageNote,icon:const Icon(Icons.add_photo_alternate_outlined),label:const Text('選取商品照片')),const SizedBox(height:20),const Card(child:Padding(padding:EdgeInsets.all(20),child:Text('待完成：一鍵去背、平台照片尺寸與版型轉換、批次另存。')))]));
  Widget _syncPage()=>Padding(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('雲端同步',style:Theme.of(context).textTheme.headlineMedium),const SizedBox(height:8),const Card(child:Padding(padding:EdgeInsets.all(20),child:Text('尚未連接既有商品雲端 API。現行 API 使用手機共用通行碼，沒有授權人員個人登入、管理員停用或操作稽核端點；為避免把共用密鑰包進 EXE，雲端下載與上傳目前停用。'))),const SizedBox(height:12),Text('本機草稿商品：${products.length} 筆'),const Text('可先用 CSV 匯入／匯出測試資料；本機帳號不會同步到其他電腦。') ]));
}

