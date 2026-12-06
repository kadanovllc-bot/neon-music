package main

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type fakeChatStore struct {
	directID        string
	groupID         string
	groupErr        error
	groupTitle      string
	groupMembers    []string
	items           []chatSummary
	messages        []chatMessage
	sendErr         error
	markErr         error
	replyTo         string
	reaction        string
	reactionEnabled bool
	reactionErr     error
	editBody        string
	editErr         error
	deleteErr       error
}

func (f *fakeChatStore) CreateDirect(context.Context, string, string) (string, error) {
	return f.directID, nil
}
func (f *fakeChatStore) CreateGroup(_ context.Context, _ string, title string, members []string) (string, error) {
	f.groupTitle = title
	f.groupMembers = members
	return f.groupID, f.groupErr
}
func (f *fakeChatStore) ListMemberIDs(context.Context, string) ([]string, error) {
	return []string{"user-1", "user-2"}, nil
}
func (f *fakeChatStore) ListChats(context.Context, string) ([]chatSummary, error) {
	return f.items, nil
}
func (f *fakeChatStore) ListMessages(context.Context, string, string, string, int) ([]chatMessage, error) {
	return f.messages, nil
}
func (f *fakeChatStore) SendMessage(_ context.Context, user, chat, client, body, reply string, now time.Time) (chatMessage, error) {
	f.replyTo = reply
	if f.sendErr != nil {
		return chatMessage{}, f.sendErr
	}
	return chatMessage{ID: "message-1", ConversationID: chat, SenderID: user, Body: body, Kind: "text", ClientMessageID: client, CreatedAt: now.Format(time.RFC3339Nano)}, nil
}
func (f *fakeChatStore) MarkRead(context.Context, string, string, time.Time) error { return f.markErr }
func chatRequestContext(r *http.Request) *http.Request                             { return profileRequestContext(r) }
func TestChatUUIDValidation(t *testing.T) {
	if !isUUIDString("550e8400-e29b-41d4-a716-446655440000") {
		t.Fatal("valid UUID rejected")
	}
	for _, v := range []string{"", "not-a-uuid", "550e8400-e29b-41d4-a716-44665544000z"} {
		if isUUIDString(v) {
			t.Fatalf("invalid UUID accepted: %q", v)
		}
	}
}
func TestCreateDirectChatHandler(t *testing.T) {
	store := &fakeChatStore{directID: "550e8400-e29b-41d4-a716-446655440000"}
	a := &authHTTP{chats: store}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/direct", strings.NewReader(`{"recipient":"550e8400-e29b-41d4-a716-446655440001"}`)))
	res := httptest.NewRecorder()
	a.createDirectChat(res, req)
	if res.Code != http.StatusOK || !strings.Contains(res.Body.String(), store.directID) {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}
func TestCreateDirectChatRejectsInvalidUserID(t *testing.T) {
	a := &authHTTP{chats: &fakeChatStore{}}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/direct", strings.NewReader(`{"recipient":"x"}`)))
	res := httptest.NewRecorder()
	a.createDirectChat(res, req)
	if res.Code != http.StatusBadRequest {
		t.Fatalf("status=%d", res.Code)
	}
}
func TestSendChatMessageHandler(t *testing.T) {
	store := &fakeChatStore{}
	a := &authHTTP{chats: store}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages", strings.NewReader(`{"client_message_id":"client-1","body":"hello"}`)))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	res := httptest.NewRecorder()
	a.sendChatMessage(res, req)
	if res.Code != http.StatusCreated || !strings.Contains(res.Body.String(), "\"body\":\"hello\"") {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}
func TestSendChatMessageMapsIdempotencyConflict(t *testing.T) {
	a := &authHTTP{chats: &fakeChatStore{sendErr: errChatIdempotencyConflict}}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages", strings.NewReader(`{"client_message_id":"client-1","body":"hello"}`)))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	res := httptest.NewRecorder()
	a.sendChatMessage(res, req)
	if res.Code != http.StatusConflict {
		t.Fatalf("status=%d", res.Code)
	}
}
func TestMarkChatReadMapsMissingChat(t *testing.T) {
	a := &authHTTP{chats: &fakeChatStore{markErr: errChatNotFound}}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/read", nil))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	res := httptest.NewRecorder()
	a.markChatRead(res, req)
	if res.Code != http.StatusNotFound {
		t.Fatalf("status=%d", res.Code)
	}
}

func TestCreateGroupChatHandler(t *testing.T) {
	store := &fakeChatStore{groupID: "550e8400-e29b-41d4-a716-446655440099"}
	a := &authHTTP{chats: store}
	body := `{"title":"Музыкальная команда","members":["550e8400-e29b-41d4-a716-446655440001","music_friend"]}`
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/groups", strings.NewReader(body)))
	res := httptest.NewRecorder()
	a.createGroupChat(res, req)
	if res.Code != http.StatusCreated || !strings.Contains(res.Body.String(), store.groupID) {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
	if store.groupTitle != "Музыкальная команда" || len(store.groupMembers) != 2 {
		t.Fatalf("group payload not forwarded: %+v", store)
	}
}
func TestCreateGroupChatRejectsInvalidMemberList(t *testing.T) {
	a := &authHTTP{chats: &fakeChatStore{}}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/groups", strings.NewReader(`{"title":"Группа","members":[]}`)))
	res := httptest.NewRecorder()
	a.createGroupChat(res, req)
	if res.Code != http.StatusBadRequest {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}

func TestSendChatMessageForwardsReplyReference(t *testing.T) {
	store := &fakeChatStore{}
	a := &authHTTP{chats: store}
	req := chatRequestContext(httptest.NewRequest(http.MethodPost, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages", strings.NewReader(`{"client_message_id":"client-reply","body":"answer","reply_to_message_id":"550e8400-e29b-41d4-a716-446655440010"}`)))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	res := httptest.NewRecorder()
	a.sendChatMessage(res, req)
	if res.Code != http.StatusCreated {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
	if store.replyTo != "550e8400-e29b-41d4-a716-446655440010" {
		t.Fatalf("reply reference not forwarded: %q", store.replyTo)
	}
}

func (f *fakeChatStore) SetReaction(_ context.Context, _ string, _ string, _ string, reaction string, enabled bool) error {
	f.reaction = reaction
	f.reactionEnabled = enabled
	return f.reactionErr
}
func TestSetChatReactionHandler(t *testing.T) {
	store := &fakeChatStore{}
	a := &authHTTP{chats: store}
	req := chatRequestContext(httptest.NewRequest(http.MethodPut, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages/550e8400-e29b-41d4-a716-446655440010/reactions", strings.NewReader(`{"reaction":"❤️"}`)))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	req.SetPathValue("messageId", "550e8400-e29b-41d4-a716-446655440010")
	res := httptest.NewRecorder()
	a.setChatReaction(res, req)
	if res.Code != http.StatusOK || store.reaction != "❤️" || !store.reactionEnabled {
		t.Fatalf("status=%d body=%s reaction=%q enabled=%v", res.Code, res.Body.String(), store.reaction, store.reactionEnabled)
	}
}
func TestSetChatReactionRejectsUnsupportedEmoji(t *testing.T) {
	a := &authHTTP{chats: &fakeChatStore{}}
	req := chatRequestContext(httptest.NewRequest(http.MethodPut, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages/550e8400-e29b-41d4-a716-446655440010/reactions", strings.NewReader(`{"reaction":"🚀"}`)))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	req.SetPathValue("messageId", "550e8400-e29b-41d4-a716-446655440010")
	res := httptest.NewRecorder()
	a.setChatReaction(res, req)
	if res.Code != http.StatusBadRequest {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}

func (f *fakeChatStore) EditMessage(_ context.Context, _ string, _ string, _ string, body string, _ time.Time) error {
	f.editBody = body
	return f.editErr
}
func (f *fakeChatStore) DeleteMessage(context.Context, string, string, string, time.Time) error {
	return f.deleteErr
}
func TestEditChatMessageHandler(t *testing.T) {
	store := &fakeChatStore{}
	a := &authHTTP{chats: store}
	req := chatRequestContext(httptest.NewRequest(http.MethodPatch, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages/550e8400-e29b-41d4-a716-446655440010", strings.NewReader(`{"body":"edited text"}`)))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	req.SetPathValue("messageId", "550e8400-e29b-41d4-a716-446655440010")
	res := httptest.NewRecorder()
	a.editChatMessage(res, req)
	if res.Code != http.StatusOK || store.editBody != "edited text" {
		t.Fatalf("status=%d body=%s edit=%q", res.Code, res.Body.String(), store.editBody)
	}
}
func TestDeleteChatMessageHandler(t *testing.T) {
	store := &fakeChatStore{}
	a := &authHTTP{chats: store}
	req := chatRequestContext(httptest.NewRequest(http.MethodDelete, "/v1/chats/550e8400-e29b-41d4-a716-446655440000/messages/550e8400-e29b-41d4-a716-446655440010", nil))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	req.SetPathValue("messageId", "550e8400-e29b-41d4-a716-446655440010")
	res := httptest.NewRecorder()
	a.deleteChatMessage(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}

func TestChatEventHubPublishesOnlyToSubscribedUserIDs(t *testing.T) {
	hub := newChatEventHub()
	recipient, cancelRecipient := hub.subscribe("recipient")
	defer cancelRecipient()
	unrelated, cancelUnrelated := hub.subscribe("unrelated")
	defer cancelUnrelated()
	event := chatLiveEvent{Type: "chat.message", ConversationID: "conversation-1", Message: chatMessage{ID: "message-1"}}
	hub.publish([]string{"recipient"}, event)
	select {
	case got := <-recipient:
		if got.Type != event.Type || got.ConversationID != event.ConversationID || got.Message.ID != event.Message.ID {
			t.Fatalf("unexpected event: %+v", got)
		}
	case <-time.After(time.Second):
		t.Fatal("recipient did not receive live event")
	}
	select {
	case got := <-unrelated:
		t.Fatalf("unrelated user received event: %+v", got)
	default:
	}
}

func TestChatEventHubDropsOldestEventWhenSubscriberIsSlow(t *testing.T) {
	hub := newChatEventHub()
	ch, cancel := hub.subscribe("recipient")
	defer cancel()
	for i := 0; i < 20; i++ {
		hub.publish([]string{"recipient"}, chatLiveEvent{ConversationID: "c", Message: chatMessage{ID: fmt.Sprintf("m-%d", i)}})
	}
	if got := <-ch; got.Message.ID != "m-4" {
		t.Fatalf("expected bounded queue to retain newest events, got %q", got.Message.ID)
	}
}
