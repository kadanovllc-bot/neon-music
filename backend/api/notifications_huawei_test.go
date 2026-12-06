package main

import (
 "context"
 "encoding/json"
 "net/http"
 "net/http/httptest"
 "strings"
 "testing"
)
func TestHuaweiPushSenderGetsTokenAndSendsNotification(t *testing.T){
 var tokenCalls,pushCalls int
 server:=httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){
  switch r.URL.Path{
  case "/oauth2/v3/token":
   tokenCalls++;if r.Method!=http.MethodPost{t.Fatalf("oauth method=%s",r.Method)}
   if err:=r.ParseForm();err!=nil{t.Fatal(err)}
   if r.Form.Get("client_id")!="client-id"||r.Form.Get("client_secret")!="secret"{t.Fatal("oauth credentials missing")}
   w.Header().Set("Content-Type","application/json");_,_=w.Write([]byte(\`{"access_token":"access-token","expires_in":3600}\`))
  case "/v1/app-id/messages:send":
   pushCalls++;if r.Header.Get("Authorization")!="Bearer access-token"{t.Fatal("missing bearer token")}
   var payload struct{ValidateOnly bool \`json:"validate_only"\`;Message struct{Notification map[string]string \`json:"notification"\`;Token []string \`json:"token"\`} \`json:"message"\`}
   if err:=json.NewDecoder(r.Body).Decode(&payload);err!=nil{t.Fatal(err)}
   if payload.ValidateOnly||payload.Message.Notification["title"]!="Эфир"||len(payload.Message.Token)!=2{t.Fatalf("unexpected push payload: %+v",payload)}
   w.Header().Set("Content-Type","application/json");_,_=w.Write([]byte(\`{"code":"80000000","msg":"success"}\`))
  default:http.NotFound(w,r)
  }
 }))
 defer server.Close()
 sender:=newHuaweiPushSender(huaweiPushConfig{AppID:"app-id",ClientID:"client-id",ClientSecret:"secret"})
 sender.oauthURL=server.URL+"/oauth2/v3/token";sender.pushURL=server.URL
 if err:=sender.Send(context.Background(),[]string{"token-1","token-2"},"Эфир","Новое сообщение");err!=nil{t.Fatal(err)}
 if err:=sender.Send(context.Background(),[]string{"token-1"},"Эфир","Новое сообщение");err!=nil{t.Fatal(err)}
 if tokenCalls!=1||pushCalls!=2{t.Fatalf("oauth calls=%d push calls=%d",tokenCalls,pushCalls)}
}
func TestHuaweiPushSenderRejectsUnconfiguredOrFailedProvider(t *testing.T){
 sender:=newHuaweiPushSender(huaweiPushConfig{})
 if err:=sender.Send(context.Background(),[]string{"token"},"Эфир","Новое сообщение");err==nil{t.Fatal("expected missing config error")}
 server:=httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){if strings.Contains(r.URL.Path,"oauth2"){_,_=w.Write([]byte(\`{"access_token":"x","expires_in":3600}\`));return};_,_=w.Write([]byte(\`{"code":"80300002","msg":"permission denied"}\`))}))
 defer server.Close()
 sender=newHuaweiPushSender(huaweiPushConfig{AppID:"app",ClientID:"id",ClientSecret:"secret"});sender.oauthURL=server.URL+"/oauth2/v3/token";sender.pushURL=server.URL
 if err:=sender.Send(context.Background(),[]string{"token"},"Эфир","Новое сообщение");err==nil{t.Fatal("expected provider rejection")}
}
