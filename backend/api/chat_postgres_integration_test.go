package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"testing"
	"time"
)

func TestPostgresChatRepositoryIntegration(t *testing.T) {
	databaseURL := os.Getenv("DATABASE_URL")
	if databaseURL == "" {
		t.Skip("DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	db, err := openDatabase(ctx, databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Now().UTC()
	suffix := fmt.Sprintf("%d", now.UnixNano())
	tail := suffix[len(suffix)-8:]
	accounts := newPostgresAccountStore(db)
	first, err := accounts.Register(ctx, accountRegistration{Email: "chat-a-" + suffix + "@example.test", Username: "chat_a_" + tail, DisplayName: "Chat A", Password: "CorrectHorseBattery!2026", DeviceLabel: "chat integration"}, now)
	if err != nil {
		t.Fatal(err)
	}
	second, err := accounts.Register(ctx, accountRegistration{Email: "chat-b-" + suffix + "@example.test", Username: "chat_b_" + tail, DisplayName: "Chat B", Password: "CorrectHorseBattery!2026", DeviceLabel: "chat integration"}, now)
	if err != nil {
		t.Fatal(err)
	}
	store := newPostgresChatStore(db)
	conversationID, err := store.CreateDirect(ctx, first.UserID, second.UserID)
	if err != nil {
		t.Fatal(err)
	}
	sameID, err := store.CreateDirect(ctx, second.UserID, "chat_a_"+tail)
	if err != nil {
		t.Fatal(err)
	}
	if sameID != conversationID {
		t.Fatalf("direct conversation not idempotent: %s != %s", sameID, conversationID)
	}
	if _, err := db.ExecContext(ctx, `UPDATE user_privacy_settings SET allow_direct_messages='members' WHERE user_id=$1::uuid`, second.UserID); err != nil {
		t.Fatal(err)
	}
	membersOnlyID, err := store.CreateDirect(ctx, first.UserID, second.UserID)
	if err != nil || membersOnlyID != conversationID {
		t.Fatalf("existing conversation should remain available to members: id=%s err=%v", membersOnlyID, err)
	}
	sent, err := store.SendMessage(ctx, first.UserID, conversationID, "client-"+suffix, "hello from Efir", "", now)
	if err != nil {
		t.Fatal(err)
	}
	if err := store.SetReaction(ctx, second.UserID, conversationID, sent.ID, "❤️", true); err != nil {
		t.Fatalf("add reaction: %v", err)
	}
	if err := store.SetReaction(ctx, second.UserID, conversationID, sent.ID, "❤️", true); err != nil {
		t.Fatalf("idempotent reaction add: %v", err)
	}
	var reactionCount int
	if err := db.QueryRowContext(ctx, `SELECT count(*) FROM message_reactions WHERE message_id=$1::uuid AND user_id=$2::uuid AND reaction='❤️'`, sent.ID, second.UserID).Scan(&reactionCount); err != nil {
		t.Fatal(err)
	}
	if reactionCount != 1 {
		t.Fatalf("expected one reaction after duplicate add, got %d", reactionCount)
	}
	if err := store.SetReaction(ctx, "550e8400-e29b-41d4-a716-446655440000", conversationID, sent.ID, "❤️", true); !errors.Is(err, errChatNotFound) {
		t.Fatalf("non-member reaction error=%v", err)
	}
	if err := store.SetReaction(ctx, second.UserID, conversationID, sent.ID, "🚀", true); !errors.Is(err, errChatInvalid) {
		t.Fatalf("unsupported reaction error=%v", err)
	}
	if err := store.SetReaction(ctx, second.UserID, conversationID, sent.ID, "❤️", false); err != nil {
		t.Fatalf("remove reaction: %v", err)
	}
	if err := db.QueryRowContext(ctx, `SELECT count(*) FROM message_reactions WHERE message_id=$1::uuid AND user_id=$2::uuid`, sent.ID, second.UserID).Scan(&reactionCount); err != nil {
		t.Fatal(err)
	}
	if reactionCount != 0 {
		t.Fatalf("expected reaction removal, got %d remaining", reactionCount)
	}

	duplicate, err := store.SendMessage(ctx, first.UserID, conversationID, "client-"+suffix, "hello from Efir", "", now.Add(time.Second))
	if err != nil {
		t.Fatal(err)
	}
	if duplicate.ID != sent.ID {
		t.Fatalf("retry created a second message: %s != %s", duplicate.ID, sent.ID)
	}
	var queued int
	if err := db.QueryRowContext(ctx, `SELECT count(*) FROM notification_outbox WHERE message_id=$1::uuid AND recipient_user_id=$2::uuid AND status='pending'`, sent.ID, second.UserID).Scan(&queued); err != nil {
		t.Fatal(err)
	}
	if queued != 1 {
		t.Fatalf("expected one durable notification, got %d", queued)
	}
	notificationJobs, err := newPostgresNotificationStore(db).ClaimPending(ctx, "chat-integration-worker", 100, now.Add(time.Minute))
	if err != nil {
		t.Fatal(err)
	}
	foundJob := false
	for _, job := range notificationJobs {
		if job.ID != "" && job.MessageID == sent.ID && job.RecipientUserID == second.UserID {
			foundJob = true
			if err := newPostgresNotificationStore(db).MarkDelivered(ctx, job.ID, "chat-integration-worker", now.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}
		}
	}
	if !foundJob {
		t.Fatalf("notification outbox did not lease message %s", sent.ID)
	}
	if _, err := store.SendMessage(ctx, first.UserID, conversationID, "client-"+suffix, "different payload", "", now); !errors.Is(err, errChatIdempotencyConflict) {
		t.Fatalf("idempotency conflict error=%v", err)
	}
	inbox, err := store.ListChats(ctx, second.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if len(inbox) != 1 || inbox[0].UnreadCount != 1 {
		t.Fatalf("unexpected recipient inbox: %+v", inbox)
	}
	messages, err := store.ListMessages(ctx, second.UserID, conversationID, "", 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(messages) != 1 || messages[0].Body != "hello from Efir" {
		t.Fatalf("unexpected messages: %+v", messages)
	}
	var deliveredAt, readAt sql.NullTime
	if err := db.QueryRowContext(ctx, `SELECT delivered_at,read_at FROM message_receipts WHERE message_id=$1::uuid AND user_id=$2::uuid`, sent.ID, second.UserID).Scan(&deliveredAt, &readAt); err != nil {
		t.Fatal(err)
	}
	if !deliveredAt.Valid || readAt.Valid {
		t.Fatalf("expected delivered but unread receipt: delivered=%v read=%v", deliveredAt, readAt)
	}
	if err := store.MarkRead(ctx, second.UserID, conversationID, now.Add(2*time.Second)); err != nil {
		t.Fatal(err)
	}
	if err := db.QueryRowContext(ctx, `SELECT delivered_at,read_at FROM message_receipts WHERE message_id=$1::uuid AND user_id=$2::uuid`, sent.ID, second.UserID).Scan(&deliveredAt, &readAt); err != nil {
		t.Fatal(err)
	}
	if !deliveredAt.Valid || !readAt.Valid {
		t.Fatalf("expected delivered and read receipt: delivered=%v read=%v", deliveredAt, readAt)
	}
	senderView, err := store.ListMessages(ctx, first.UserID, conversationID, "", 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(senderView) != 1 || senderView[0].DeliveredAt == "" || senderView[0].ReadAt == "" {
		t.Fatalf("sender history missing receipt status: %+v", senderView)
	}
	inbox, err = store.ListChats(ctx, second.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if inbox[0].UnreadCount != 0 {
		t.Fatalf("unread count after read=%d", inbox[0].UnreadCount)
	}
	if _, err := db.ExecContext(ctx, `UPDATE user_privacy_settings SET allow_direct_messages='nobody' WHERE user_id=$1::uuid`, second.UserID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.CreateDirect(ctx, first.UserID, second.UserID); !errors.Is(err, errChatBlocked) {
		t.Fatalf("nobody policy direct creation error=%v", err)
	}
	if _, err := store.SendMessage(ctx, first.UserID, conversationID, "nobody-"+suffix, "privacy blocked", "", now); !errors.Is(err, errChatBlocked) {
		t.Fatalf("nobody policy send error=%v", err)
	}
	if _, err := db.ExecContext(ctx, `UPDATE user_privacy_settings SET allow_direct_messages='everyone' WHERE user_id=$1::uuid`, second.UserID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.ListMessages(ctx, "550e8400-e29b-41d4-a716-446655440000", conversationID, "", 50); !errors.Is(err, errChatNotFound) {
		t.Fatalf("non-member access error=%v", err)
	}
	groupID, err := store.CreateGroup(ctx, first.UserID, "Музыкальная команда", []string{second.UserID})
	if err != nil {
		t.Fatal(err)
	}
	groupMessage, err := store.SendMessage(ctx, first.UserID, groupID, "group-client-"+suffix, "Привет группе", "", now.Add(3*time.Second))
	if err != nil {
		t.Fatal(err)
	}
	if err := store.EditMessage(ctx, first.UserID, groupID, groupMessage.ID, "Обновлённое сообщение", now.Add(4*time.Second)); err != nil {
		t.Fatalf("edit own group message: %v", err)
	}
	var editedBody string
	var editedAt sql.NullTime
	if err := db.QueryRowContext(ctx, `SELECT body,edited_at FROM messages WHERE id=$1::uuid`, groupMessage.ID).Scan(&editedBody, &editedAt); err != nil {
		t.Fatal(err)
	}
	if editedBody != "Обновлённое сообщение" || !editedAt.Valid {
		t.Fatalf("message edit not persisted: body=%q edited_at=%v", editedBody, editedAt)
	}
	if err := store.EditMessage(ctx, second.UserID, groupID, groupMessage.ID, "Чужое изменение", now.Add(5*time.Second)); !errors.Is(err, errChatNotFound) {
		t.Fatalf("editing another user's message error=%v", err)
	}
	if err := store.DeleteMessage(ctx, second.UserID, groupID, groupMessage.ID, now.Add(6*time.Second)); !errors.Is(err, errChatNotFound) {
		t.Fatalf("deleting another user's message error=%v", err)
	}
	if err := store.DeleteMessage(ctx, first.UserID, groupID, groupMessage.ID, now.Add(7*time.Second)); err != nil {
		t.Fatalf("delete own message: %v", err)
	}
	var deletedAt sql.NullTime
	if err := db.QueryRowContext(ctx, `SELECT deleted_at FROM messages WHERE id=$1::uuid`, groupMessage.ID).Scan(&deletedAt); err != nil {
		t.Fatal(err)
	}
	if !deletedAt.Valid {
		t.Fatal("message soft delete timestamp was not stored")
	}

	if groupMessage.ConversationID != groupID {
		t.Fatalf("group message conversation=%s want=%s", groupMessage.ConversationID, groupID)
	}
	groupInbox, err := store.ListChats(ctx, second.UserID)
	if err != nil {
		t.Fatal(err)
	}
	foundGroup := false
	for _, item := range groupInbox {
		if item.ID == groupID && item.Type == "group" && item.Title == "Музыкальная команда" {
			foundGroup = true
		}
	}
	if !foundGroup {
		t.Fatalf("group not visible in member inbox: %+v", groupInbox)
	}
	if _, err := store.CreateGroup(ctx, first.UserID, "Дублирующая группа", []string{second.UserID, second.UserID}); !errors.Is(err, errChatInvalid) {
		t.Fatalf("duplicate group member error=%v", err)
	}
	if _, err := db.ExecContext(ctx, `INSERT INTO user_blocks(blocker_user_id,blocked_user_id) VALUES($1::uuid,$2::uuid) ON CONFLICT DO NOTHING`, first.UserID, second.UserID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.SendMessage(ctx, first.UserID, conversationID, "blocked-"+suffix, "blocked message", "", now); !errors.Is(err, errChatBlocked) {
		t.Fatalf("blocked send error=%v", err)
	}
}
