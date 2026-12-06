package main

import (
 "context"
 "net/http"
 "net/http/httptest"
 "strings"
 "testing"
 "time"
)
type fakeChatStore struct { directID string; items []chatSummary; messages []chatMessage; sendErr error; markErr error }
func(f *fakeChatStore)CreateDirect(context.Context,string,string)(string,error){return f.directID,nil}
func(f *fakeChatStore)ListChats(context.Context,string)([]chatSummary,error){return f.items,nil}
func(f *fakeChatStore)ListMessages(context.Context,string,string,string,int)([]chatMessage,error){return f.messages,nil}
func(f *fakeChatStore)SendMessage(_ context.Context,user,chat,client,body string,now time.Time)(chatMessage,error){if f.sendErr!=nil{return chatMessage{},f.sendErr};return chatMessage{ID:"message-1",ConversationID:chat,SenderID:user,Body:body,Kind:"text",ClientMessageID:client,CreatedAt:now.Format(time.RFC3339Nano)},nil}
func(f *fakeChatStore)MarkRead(context.Context,string,string,time.Time)error{return f.markErr}
func chatRequestContext(r *http.Request)*http.Request{return profileRequestContext(r)}
func TestChatUUIDValidation(t *testing.T){
 if !isUUIDString("550e8400-e29b-41d4-a716-446655440000"){t.Fatal("valid UUID rejected")}
 for _,v:=range []string{"","not-a-uuid","550e8400-e29b-41d4-a716-44665544000z"}{if isUUIDString(v){t.Fatalf("invalid UUID accepted: %q",v)}}
}
func TestCreateDirectChatHandler(t *testing.T){
 store:=&fakeChatStore{directID:"550e8400-e29b-41d4-a716-446655440000"};a:=&authHTTP{chats:store}
 req:=chatRequestContext(httptest.NewRequest(http.MethodPost,"/v1/chats/direct",strings.NewReader(\`{"recipient_user_id":"550e8400-e29b-41d4-a716-446655440001"}\`)))
 res:=httptest.NewRecorder();a.createDirectChat(res,req)
 if res.Code!=http.StatusOK||!strings.Contains(res.Body.String(),store.directID){t.Fatalf("status=%d body=%s",res.Code,res.Body.String())}
}
func TestCreateDirectChatRejectsInvalidUserID(t *testing.T){
 a:=&authHTTP{chats:&fakeChatStore{}}
 req:=chatRequestContext(httptest.NewRequest(http.MethodPost,"/v1/chats/direct",strings.NewReader(\`{"recipient_user_id":"bad"}\`)))
 res:=httptest.NewRecorder();a.createDirectChat(res,req)
 if res.Code!=http.StatusBadRequest{t.Fatalf("status=%d",res.Code)}
}
func TestSendChatMessageHandler(t *testing.T){
 store:=&fakeChatStore{};a:=&authHTTP{chats:store}
 req:=chatRequestContext(httptest.NewRequest(http.MethodPost,"/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages",strings.NewReader(\`{"client_message_id":"client-1","body":"hello"}\`)))
 req.SetPathValue("id","550e8400-e29b-41d4-a716-446655440000")
 res:=httptest.NewRecorder();a.sendChatMessage(res,req)
 if res.Code!=http.StatusCreated||!strings.Contains(res.Body.String(),"\\\"body\\\":\\\"hello\\\""){t.Fatalf("status=%d body=%s",res.Code,res.Body.String())}
}
func TestSendChatMessageMapsIdempotencyConflict(t *testing.T){
 a:=&authHTTP{chats:&fakeChatStore{sendErr:errChatIdempotencyConflict}}
 req:=chatRequestContext(httptest.NewRequest(http.MethodPost,"/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages",strings.NewReader(\`{"client_message_id":"client-1","body":"hello"}\`)))
 req.SetPathValue("id","550e8400-e29b-41d4-a716-446655440000")
 res:=httptest.NewRecorder();a.sendChatMessage(res,req)
 if res.Code!=http.StatusConflict{t.Fatalf("status=%d",res.Code)}
}
func TestMarkChatReadMapsMissingChat(t *testing.T){
 a:=&authHTTP{chats:&fakeChatStore{markErr:errChatNotFound}}
 req:=chatRequestContext(httptest.NewRequest(http.MethodPost,"/v1/chats/550e8400-e29b-41d4-a716-446655440000/read",nil))
 req.SetPathValue("id","550e8400-e29b-41d4-a716-446655440000")
 res:=httptest.NewRecorder();a.markChatRead(res,req)
 if res.Code!=http.StatusNotFound{t.Fatalf("status=%d",res.Code)}
}
