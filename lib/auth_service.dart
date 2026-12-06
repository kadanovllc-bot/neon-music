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
class EfirAuthService {
 EfirAuthService._();
 static final instance=EfirAuthService._();
 static const apiBaseUrl=String.fromEnvironment('EFIR_API_BASE_URL',defaultValue:'');
 static bool get isConfigured=>apiBaseUrl.trim().startsWith('https://')||apiBaseUrl.trim().startsWith('http://10.');
 static const _storage=FlutterSecureStorage(aOptions:AndroidOptions(encryptedSharedPreferences:true));
 static const _accessKey='efir_auth_access_v1',_refreshKey='efir_auth_refresh_v1',_userKey='efir_auth_user_v1';
 final HttpClient _client=HttpClient()..connectionTimeout=const Duration(seconds:8);
 String? _accessToken,_refreshToken,_userId;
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
  _accessToken=await _storage.read(key:_accessKey);
  _refreshToken=await _storage.read(key:_refreshKey);
  _userId=await _storage.read(key:_userKey);
  if(_refreshToken==null)return;
  try{
   final data=await _request('POST','/v1/auth/refresh',{'refresh_token':_refreshToken,'device_label':'Android'},auth:false,retry:false);
   await _saveTokens(data);
  }on EfirAuthException catch(e){
   if(e.message=='Сеанс истёк. Войдите снова.')await _clearTokens();
   rethrow;
  }
 }
 Future<void> login({required String email,required String password,required String deviceLabel})async{
  final data=await _request('POST','/v1/auth/login',{'email':email,'password':password,'device_label':deviceLabel},auth:false);
  await _saveTokens(data);
 }
 Future<void> register({required String email,required String password,required String username,required String displayName,required String deviceLabel})async{
  final data=await _request('POST','/v1/auth/register',{'email':email,'password':password,'username':username,'display_name':displayName,'device_label':deviceLabel},auth:false);
  await _saveTokens(data);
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
    final refreshed=await _request('POST','/v1/auth/refresh',{'refresh_token':_refreshToken,'device_label':'Android'},auth:false,retry:false);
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
