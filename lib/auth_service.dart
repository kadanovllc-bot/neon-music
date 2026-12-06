import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class EfirAuthException implements Exception {
 final String message;
 const EfirAuthException(this.message);
}
class EfirDeviceSession {
 final String id,deviceLabel;
 final DateTime lastUsed;
 final bool current;
 const EfirDeviceSession({required this.id,required this.deviceLabel,required this.lastUsed,required this.current});
 factory EfirDeviceSession.fromJson(Map<String,dynamic> json)=>EfirDeviceSession(
  id:json['id'] as String? ?? '',
  deviceLabel:json['device_label'] as String? ?? '',
  lastUsed:DateTime.tryParse(json['last_used_at'] as String? ?? '')??DateTime.fromMillisecondsSinceEpoch(0),
  current:json['current'] as bool? ?? false,
 );
}

class EfirChatSummary {
 final String id,type,title,otherUserId,otherDisplayName,otherUsername,lastMessage,lastMessageAt;
 final int unreadCount;
 const EfirChatSummary({required this.id,required this.type,required this.title,required this.otherUserId,required this.otherDisplayName,required this.otherUsername,required this.lastMessage,required this.lastMessageAt,required this.unreadCount});
 factory EfirChatSummary.fromJson(Map<String,dynamic> j)=>EfirChatSummary(
  id:j['id'] as String? ?? '',type:j['type'] as String? ?? 'direct',title:j['title'] as String? ?? '',
  otherUserId:j['other_user_id'] as String? ?? '',otherDisplayName:j['other_display_name'] as String? ?? '',
  otherUsername:j['other_username'] as String? ?? '',lastMessage:j['last_message'] as String? ?? '',
  lastMessageAt:j['last_message_at'] as String? ?? '',unreadCount:(j['unread_count'] as num?)?.toInt()??0);
}
class EfirChatMessage {
 final String id,conversationId,senderId,body,kind,clientMessageId,replyToMessageId,createdAt,deliveredAt,readAt;
 const EfirChatMessage({required this.id,required this.conversationId,required this.senderId,required this.body,required this.kind,required this.clientMessageId,required this.replyToMessageId,required this.createdAt,required this.deliveredAt,required this.readAt});
 factory EfirChatMessage.fromJson(Map<String,dynamic> j)=>EfirChatMessage(
  id:j['id'] as String? ?? '',conversationId:j['conversation_id'] as String? ?? '',
  senderId:j['sender_id'] as String? ?? '',body:j['body'] as String? ?? '',
  kind:j['kind'] as String? ?? 'text',clientMessageId:j['client_message_id'] as String? ?? '',replyToMessageId:j['reply_to_message_id'] as String? ?? '',
  createdAt:j['created_at'] as String? ?? '',deliveredAt:j['delivered_at'] as String? ?? '',readAt:j['read_at'] as String? ?? '');
}

class EfirAuthService {
 EfirAuthService._();
 static final instance=EfirAuthService._();
 static const apiBaseUrl=String.fromEnvironment('EFIR_API_BASE_URL',defaultValue:'');
 static bool get isConfigured=>apiBaseUrl.trim().startsWith('https://')||apiBaseUrl.trim().startsWith('http://10.');
 static const _storage=FlutterSecureStorage(aOptions:AndroidOptions(encryptedSharedPreferences:true));
 static String get _platformName {
  if(Platform.isIOS)return 'ios';
  if(Platform.isAndroid)return 'android';
  if(Platform.isMacOS||Platform.isWindows||Platform.isLinux)return 'desktop';
  return 'web';
 }
 static String get currentDeviceLabel => _deviceLabel;
 static String get _deviceLabel {
  if(Platform.isIOS)return 'iPhone / iPad';
  if(Platform.isAndroid)return 'Android';
  if(Platform.isMacOS)return 'macOS';
  if(Platform.isWindows)return 'Windows';
  if(Platform.isLinux)return 'Linux';
  return 'Web';
 }
 static const _accessKey='efir_auth_access_v1',_refreshKey='efir_auth_refresh_v1',_userKey='efir_auth_user_v1',_deviceRegisteredKey='efir_device_registered_v1';
 final HttpClient _client=HttpClient()..connectionTimeout=const Duration(seconds:8);
 String? _accessToken,_refreshToken,_userId;
 Future<void>? _refreshInFlight;
 bool get isSignedIn=>_accessToken!=null&&_refreshToken!=null;
 String? get userId=>_userId;
 Future<void> _saveTokens(Map<String,dynamic> data)async{
  _accessToken=data['access_token'] as String?;
  _refreshToken=data['refresh_token'] as String?;
  _userId=data['user_id'] as String?;
  if(_accessToken==null||_refreshToken==null||_userId==null)throw const EfirAuthException('Сервер вернул неполный ответ авторизации.');
  await _storage.write(key:_accessKey,value:_accessToken);
  await _storage.write(key:_refreshKey,value:_refreshToken);
  await _storage.write(key:_userKey,value:_userId);
 }
 Future<void> restoreSession()async{
  if(_refreshInFlight!=null){await _refreshInFlight;return;}
  _accessToken=await _storage.read(key:_accessKey);
  _refreshToken=await _storage.read(key:_refreshKey);
  _userId=await _storage.read(key:_userKey);
  if(_refreshToken==null)return;
  try{await _refreshTokens();await _ensureCurrentDeviceRegistered();}
  on EfirAuthException catch(e){if(e.message=='Сеанс истёк. Войдите снова.')await _clearTokens();rethrow;}
 }
 Future<void> _refreshTokens(){
  final pending=_refreshInFlight;
  if(pending!=null)return pending;
  final token=_refreshToken;
  if(token==null)return Future.error(const EfirAuthException('Сеанс истёк. Войдите снова.'));
  final future=()async{
   final data=await _request('POST','/v1/auth/refresh',{'refresh_token':token,'device_label':_deviceLabel},auth:false,retry:false);
   if(_refreshToken==token)await _saveTokens(data);
  }();
  _refreshInFlight=future;
  return future.whenComplete(()=>_refreshInFlight=null);
 }
 Future<void> login({required String email,required String password,required String deviceLabel})async{
  final data=await _request('POST','/v1/auth/login',{'email':email,'password':password,'device_label':deviceLabel},auth:false);
  await _saveTokens(data);
  await _ensureCurrentDeviceRegistered();
 }
 Future<void> register({required String email,required String password,required String username,required String displayName,required String deviceLabel})async{
  final data=await _request('POST','/v1/auth/register',{'email':email,'password':password,'username':username,'display_name':displayName,'device_label':deviceLabel},auth:false);
  await _saveTokens(data);
  await _ensureCurrentDeviceRegistered();
 }

 Future<void> _ensureCurrentDeviceRegistered()async{
  if(!isSignedIn||!isConfigured)return;
  try{
   final registered=await _storage.read(key:_deviceRegisteredKey);
   final parts=(registered??'').split('|');
   if(parts.length==2&&parts.first==_userId){
    final devices=await listDevices();
    if(devices.any((device)=>device['id']==parts.last))return;
   }
   final device=await registerCurrentDevice();
   final id=device['id'] as String?;
   if(id!=null&&id.isNotEmpty){
    await _storage.write(key:_deviceRegisteredKey,value:'$_userId|$id');
   }
  }catch(_){/* Retry on the next successful session restore or login. */}
 }
 Future<Map<String,dynamic>> registerCurrentDevice({String? pushToken,String? pushProvider})async{
  return _request('POST','/v1/me/devices',{'platform':_platformName,'device_label':_deviceLabel,'app_version':'1.2.9+12',if(pushToken!=null)'push_token':pushToken,if(pushProvider!=null)'push_provider':pushProvider});
 }
 Future<Map<String,dynamic>> registerPushToken({required String token,required String provider})async{
  if(!isSignedIn)throw const EfirAuthException('Войдите в аккаунт, чтобы включить уведомления.');
  final value=token.trim();
  final channel=provider.trim().toLowerCase();
  if(value.isEmpty)throw const EfirAuthException('Сервис уведомлений не вернул токен устройства.');
  final supported=Platform.isAndroid
   ? channel=='fcm'||channel=='hms'
   : Platform.isIOS&&channel=='apns';
  if(!supported)throw const EfirAuthException('Этот канал уведомлений не поддерживается на данном устройстве.');
  return registerCurrentDevice(pushToken:value,pushProvider:channel);
 }
 static Map<String,dynamic>? decodeChatEventData(List<String> dataLines){
  if(dataLines.isEmpty)return null;
  try{
   final decoded=jsonDecode(dataLines.join('\n'));
   if(decoded is Map<String,dynamic>)return decoded;
  }catch(_){/* Ignore malformed SSE payloads. */}
  return null;
 }
 Future<List<Map<String,dynamic>>> listDevices()async{
  final data=await _request('GET','/v1/me/devices',null);
  return ((data['devices'] as List?)??[]).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
 }
 Future<void> revokeDevice(String id)async{await _request('DELETE','/v1/me/devices/$id',null);}
 Future<String> createDirectChat(String recipient)async{
  final data=await _request('POST','/v1/chats/direct',{'recipient':recipient});
  return data['conversation_id'] as String? ?? '';
 }
 Future<String> createGroupChat(String title,List<String> members)async{
  final data=await _request('POST','/v1/chats/groups',{'title':title,'members':members});
  return data['conversation_id'] as String? ?? '';
 }
 Future<List<EfirChatSummary>> listChats()async{
  final data=await _request('GET','/v1/chats',null);
  return ((data['chats'] as List?)??[]).whereType<Map>().map((e)=>EfirChatSummary.fromJson(Map<String,dynamic>.from(e))).toList();
 }
 Future<List<EfirChatMessage>> listMessages(String conversationId,{DateTime? before,int limit=50})async{
  final query=Uri(queryParameters:{'limit':'$limit',if(before!=null)'before':before.toUtc().toIso8601String()}).query;
  final data=await _request('GET','/v1/chats/$conversationId/messages?$query',null);
  return ((data['messages'] as List?)??[]).whereType<Map>().map((e)=>EfirChatMessage.fromJson(Map<String,dynamic>.from(e))).toList().reversed.toList();
 }
 Future<EfirChatMessage> sendMessage(String conversationId,String body,String clientMessageId,{String? replyToMessageId})async{
  final data=await _request('POST','/v1/chats/$conversationId/messages',{'body':body,'client_message_id':clientMessageId,if(replyToMessageId!=null)'reply_to_message_id':replyToMessageId});
  return EfirChatMessage.fromJson(data);
 }
 Future<void> markChatRead(String conversationId)async{await _request('POST','/v1/chats/$conversationId/read',<String,dynamic>{});}
 Future<void> setMessageReaction(String conversationId,String messageId,String reaction,{bool enabled=true})async{
  if(enabled){
   await _request('PUT','/v1/chats/$conversationId/messages/$messageId/reactions',{'reaction':reaction});
  }else{
   final query=Uri(queryParameters:{'reaction':reaction}).query;
   await _request('DELETE','/v1/chats/$conversationId/messages/$messageId/reactions?$query',null);
  }
 }

 Future<void> editChatMessage(String conversationId,String messageId,String body)async{
  await _request('PATCH','/v1/chats/$conversationId/messages/$messageId',{'body':body});
 }
 Future<void> deleteChatMessage(String conversationId,String messageId)async{
  await _request('DELETE','/v1/chats/$conversationId/messages/$messageId',null);
 }


 Stream<Map<String,dynamic>> chatEvents() async* {
  if(!isConfigured||!isSignedIn)return;
  var retryDelay=1;
  while(isSignedIn){
   var stableConnection=false;
   try{
    final uri=Uri.parse(apiBaseUrl).resolve('/v1/events');
    final request=await _client.getUrl(uri).timeout(const Duration(seconds:10));
    request.headers.set(HttpHeaders.acceptHeader,'text/event-stream');
    if(_accessToken!=null)request.headers.set(HttpHeaders.authorizationHeader,'Bearer $_accessToken');
    final response=await request.close().timeout(const Duration(seconds:15));
    if(response.statusCode==401&&_refreshToken!=null){
     await _refreshTokens();
     continue;
    }
    if(response.statusCode<200||response.statusCode>=300){
     await response.drain<void>();
     throw EfirAuthException('Поток событий недоступен (HTTP ${response.statusCode}).');
    }
    final connectedAt=DateTime.now();
    var dataLines=<String>[];
    await for(final line in response.transform(utf8.decoder).transform(const LineSplitter())){
     if(line.isEmpty){
      if(dataLines.isNotEmpty){
       final decoded=decodeChatEventData(dataLines);
       dataLines=[];
       if(decoded!=null)yield decoded;
      }
      continue;
     }
     if(line.startsWith('data:'))dataLines.add(line.substring(5).trimLeft());
    }
    // A server may close a clean stream without a trailing blank line.
    // Dispatch its final complete data payload before reconnecting.
    if(dataLines.isNotEmpty){
     final decoded=decodeChatEventData(dataLines);
     dataLines=[];
     if(decoded!=null)yield decoded;
    }
    stableConnection=DateTime.now().difference(connectedAt)>=const Duration(seconds:30);
   }catch(error){
    // Reconnect below after a transient transport or server failure.
   }
   if(!isSignedIn)return;
   // Reset only after a stable stream; otherwise increase delay up to 15 seconds.
   retryDelay=stableConnection?1:(retryDelay*2).clamp(1,15).toInt();
   await Future<void>.delayed(Duration(seconds:retryDelay));
  }
 }

 Future<Map<String,dynamic>> getProfile()async=>_request('GET','/v1/me/profile',null);
 Future<Map<String,dynamic>> updateProfile({required String username,required String displayName,required String bio,required String profileVisibility,required bool searchableByUsername})async=>_request('PUT','/v1/me/profile',{'username':username,'display_name':displayName,'bio':bio,'profile_visibility':profileVisibility,'searchable_by_username':searchableByUsername});
 Future<List<EfirDeviceSession>> listSessions()async{
  final data=await _request('GET','/v1/me/sessions',null);
  return ((data['sessions'] as List?)??[]).whereType<Map>().map((e)=>EfirDeviceSession.fromJson(Map<String,dynamic>.from(e))).toList();
 }
 Future<void> revokeSession(String id)async{await _request('DELETE','/v1/me/sessions/$id',null);}
 Future<void> logoutAll()async{await _request('POST','/v1/auth/logout-all',<String,dynamic>{});await _clearTokens();}
 Future<void> logout()async{try{await _request('POST','/v1/auth/logout',<String,dynamic>{});}finally{await _clearTokens();}}
 Future<void> _clearTokens()async{_accessToken=null;_refreshToken=null;_userId=null;await _storage.delete(key:_accessKey);await _storage.delete(key:_refreshKey);await _storage.delete(key:_userKey);}
 Future<Map<String,dynamic>> _request(String method,String path,Map<String,dynamic>? body,{bool auth=true,bool retry=true})async{
  if(!isConfigured)throw const EfirAuthException('Адрес сервера API не настроен.');
  final uri=Uri.parse(apiBaseUrl).resolve(path);
  final request=await _client.openUrl(method,uri).timeout(const Duration(seconds:10));
  request.headers.contentType=ContentType.json;
  request.headers.set(HttpHeaders.acceptHeader,'application/json');
  if(auth&&_accessToken!=null)request.headers.set(HttpHeaders.authorizationHeader,'Bearer $_accessToken');
  if(body!=null)request.write(jsonEncode(body));
  final response=await request.close().timeout(const Duration(seconds:15));
  final text=await response.transform(utf8.decoder).join();
  Map<String,dynamic> data={};
  if(text.isNotEmpty){try{data=Map<String,dynamic>.from(jsonDecode(text) as Map);}catch(_){throw const EfirAuthException('Сервер вернул некорректный ответ.');}}
  if(response.statusCode==401&&auth&&retry&&_refreshToken!=null&&path!='/v1/auth/refresh'){
   try{
    final refreshed=await _request('POST','/v1/auth/refresh',{'refresh_token':_refreshToken,'device_label':_deviceLabel},auth:false,retry:false);
    await _saveTokens(refreshed);
    return _request(method,path,body,auth:auth,retry:false);
   }on EfirAuthException catch(e){if(e.message=='Сеанс истёк. Войдите снова.'){await _clearTokens();throw const EfirAuthException('Сеанс завершён. Войдите снова.');}rethrow;}
  }
  if(response.statusCode<200||response.statusCode>=300){
   final code=data['error'] as String? ?? '';
   final message=switch(code){'invalid_credentials'=>'Неверная почта или пароль.','account_unavailable'=>'Эта почта или имя уже заняты.','invalid_registration'=>'Проверьте данные регистрации. Пароль должен содержать не менее 12 символов.','rate_limited'=>'Слишком много запросов. Попробуйте позже.','invalid_refresh_token'=>'Сеанс истёк. Войдите снова.',_=>'Запрос не выполнен (HTTP ${response.statusCode}).'};
   throw EfirAuthException(message);
  }
  return data;
 }
}
