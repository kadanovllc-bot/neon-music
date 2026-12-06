package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

var (
	errChatNotFound            = errors.New("chat not found")
	errChatBlocked             = errors.New("chat blocked")
	errChatInvalid             = errors.New("chat request invalid")
	errChatIdempotencyConflict = errors.New("message idempotency conflict")
)

type chatSummary struct {
	ID               string `json:"id"`
	Type             string `json:"type"`
	Title            string `json:"title,omitempty"`
	OtherUserID      string `json:"other_user_id,omitempty"`
	OtherDisplayName string `json:"other_display_name,omitempty"`
	OtherUsername    string `json:"other_username,omitempty"`
	LastMessage      string `json:"last_message,omitempty"`
	LastMessageAt    string `json:"last_message_at,omitempty"`
	UnreadCount      int64  `json:"unread_count"`
}
type chatMessage struct {
	ID               string `json:"id"`
	ConversationID   string `json:"conversation_id"`
	SenderID         string `json:"sender_id"`
	Body             string `json:"body"`
	Kind             string `json:"kind"`
	ClientMessageID  string `json:"client_message_id,omitempty"`
	ReplyToMessageID string `json:"reply_to_message_id,omitempty"`
	CreatedAt        string `json:"created_at"`
	DeliveredAt      string `json:"delivered_at,omitempty"`
	ReadAt           string `json:"read_at,omitempty"`
}
type chatStore interface {
	CreateDirect(context.Context, string, string) (string, error)
	CreateGroup(context.Context, string, string, []string) (string, error)
	ListChats(context.Context, string) ([]chatSummary, error)
	ListMemberIDs(context.Context, string) ([]string, error)
	ListMessages(context.Context, string, string, string, int) ([]chatMessage, error)
	SendMessage(context.Context, string, string, string, string, string, time.Time) (chatMessage, error)
	MarkRead(context.Context, string, string, time.Time) error
	SetReaction(context.Context, string, string, string, string, bool) error
	EditMessage(context.Context, string, string, string, string, time.Time) error
	DeleteMessage(context.Context, string, string, string, time.Time) error
}
type postgresChatStore struct{ db *sql.DB }

func newPostgresChatStore(db *sql.DB) *postgresChatStore { return &postgresChatStore{db: db} }

func (s *postgresChatStore) CreateDirect(ctx context.Context, userID, recipientID string) (string, error) {
	if s == nil || s.db == nil {
		return "", errors.New("chat database unavailable")
	}
	recipientID = strings.TrimSpace(recipientID)
	if recipientID == "" {
		return "", errChatInvalid
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback() }()
	if !isUUIDString(recipientID) {
		if !profileUsernamePattern.MatchString(strings.ToLower(recipientID)) {
			return "", errChatInvalid
		}
		err = tx.QueryRowContext(ctx, `SELECT p.user_id::text FROM user_profiles p JOIN users u ON u.id=p.user_id WHERE lower(p.username)=$1 AND p.searchable_by_username=true AND p.profile_visibility='public' AND u.status='active'`, strings.ToLower(recipientID)).Scan(&recipientID)
		if errors.Is(err, sql.ErrNoRows) {
			return "", errChatNotFound
		}
		if err != nil {
			return "", err
		}
	}
	if userID == recipientID {
		return "", errChatInvalid
	}
	rows, err := tx.QueryContext(ctx, `SELECT id::text,status FROM users WHERE id IN ($1::uuid,$2::uuid) ORDER BY id FOR UPDATE`, userID, recipientID)
	if err != nil {
		return "", err
	}
	found := 0
	active := true
	for rows.Next() {
		var id, status string
		if err := rows.Scan(&id, &status); err != nil {
			rows.Close()
			return "", err
		}
		found++
		if status != "active" {
			active = false
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return "", err
	}
	rows.Close()
	if found != 2 || !active {
		return "", errChatNotFound
	}
	var blocked bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM user_blocks WHERE (blocker_user_id=$1::uuid AND blocked_user_id=$2::uuid) OR (blocker_user_id=$2::uuid AND blocked_user_id=$1::uuid))`, userID, recipientID).Scan(&blocked); err != nil {
		return "", err
	}
	if blocked {
		return "", errChatBlocked
	}
	var directPolicy string
	if err := tx.QueryRowContext(ctx, `SELECT COALESCE(allow_direct_messages,'everyone') FROM user_privacy_settings WHERE user_id=$1::uuid`, recipientID).Scan(&directPolicy); err != nil && !errors.Is(err, sql.ErrNoRows) {
		return "", err
	}
	var conversationID string
	err = tx.QueryRowContext(ctx, `
 SELECT c.id::text FROM conversations c
 JOIN conversation_members a ON a.conversation_id=c.id AND a.user_id=$1::uuid
 JOIN conversation_members b ON b.conversation_id=c.id AND b.user_id=$2::uuid
 WHERE c.conversation_type='direct'
 AND (SELECT count(*) FROM conversation_members cm WHERE cm.conversation_id=c.id)=2
 ORDER BY c.created_at LIMIT 1
 `, userID, recipientID).Scan(&conversationID)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return "", err
	}
	if err == nil && directPolicy == "nobody" {
		return "", errChatBlocked
	}
	if errors.Is(err, sql.ErrNoRows) {
		if directPolicy != "" && directPolicy != "everyone" {
			return "", errChatBlocked
		}
		if err = tx.QueryRowContext(ctx, `INSERT INTO conversations(conversation_type,created_by) VALUES('direct',$1::uuid) RETURNING id::text`, userID).Scan(&conversationID); err != nil {
			return "", err
		}
		if _, err = tx.ExecContext(ctx, `INSERT INTO conversation_members(conversation_id,user_id,role) VALUES($1::uuid,$2::uuid,'owner'),($1::uuid,$3::uuid,'member')`, conversationID, userID, recipientID); err != nil {
			return "", err
		}
	}
	if err = tx.Commit(); err != nil {
		return "", err
	}
	return conversationID, nil
}
func (s *postgresChatStore) ListChats(ctx context.Context, userID string) ([]chatSummary, error) {
	if s == nil || s.db == nil {
		return nil, errors.New("chat database unavailable")
	}
	rows, err := s.db.QueryContext(ctx, `
 SELECT c.id::text,c.conversation_type,COALESCE(c.title,''),
 COALESCE(other.user_id::text,''),COALESCE(other.display_name,''),COALESCE(other.username,''),
 COALESCE(last.body,''),COALESCE(last.created_at::text,''),
 (SELECT count(*) FROM message_receipts mr JOIN messages um ON um.id=mr.message_id WHERE mr.user_id=$1::uuid AND mr.read_at IS NULL AND um.conversation_id=c.id)
 FROM conversation_members mine JOIN conversations c ON c.id=mine.conversation_id
 LEFT JOIN LATERAL (
  SELECT u.id AS user_id,u.display_name,p.username FROM conversation_members cm JOIN users u ON u.id=cm.user_id LEFT JOIN user_profiles p ON p.user_id=u.id
  WHERE cm.conversation_id=c.id AND cm.user_id<>$1::uuid ORDER BY cm.joined_at LIMIT 1
 ) other ON true
 LEFT JOIN LATERAL (
  SELECT m.body,m.created_at FROM messages m WHERE m.conversation_id=c.id AND m.deleted_at IS NULL ORDER BY m.created_at DESC,m.id DESC LIMIT 1
 ) last ON true
 WHERE mine.user_id=$1::uuid AND mine.is_archived=false
 ORDER BY mine.is_pinned DESC,COALESCE(last.created_at,c.created_at) DESC
 LIMIT 200
 `, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]chatSummary, 0)
	for rows.Next() {
		var v chatSummary
		var lastAt sql.NullString
		if err := rows.Scan(&v.ID, &v.Type, &v.Title, &v.OtherUserID, &v.OtherDisplayName, &v.OtherUsername, &v.LastMessage, &lastAt, &v.UnreadCount); err != nil {
			return nil, err
		}
		if lastAt.Valid {
			v.LastMessageAt = lastAt.String
		}
		items = append(items, v)
	}
	return items, rows.Err()
}
func (s *postgresChatStore) ListMemberIDs(ctx context.Context, conversationID string) ([]string, error) {
	if s == nil || s.db == nil {
		return nil, errors.New("chat database unavailable")
	}
	rows, err := s.db.QueryContext(ctx, `SELECT user_id::text FROM conversation_members WHERE conversation_id=$1::uuid ORDER BY joined_at`, conversationID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	ids := make([]string, 0, 8)
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

func (s *postgresChatStore) ListMessages(ctx context.Context, userID, conversationID, before string, limit int) ([]chatMessage, error) {
	if s == nil || s.db == nil {
		return nil, errors.New("chat database unavailable")
	}
	var member bool
	if err := s.db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM conversation_members WHERE conversation_id=$1::uuid AND user_id=$2::uuid)`, conversationID, userID).Scan(&member); err != nil {
		return nil, err
	}
	if !member {
		return nil, errChatNotFound
	}
	// A successful history fetch confirms delivery to the recipient.
	if _, err := s.db.ExecContext(ctx, `UPDATE message_receipts mr SET delivered_at=COALESCE(mr.delivered_at,now()) FROM messages m WHERE mr.message_id=m.id AND mr.user_id=$1::uuid AND m.conversation_id=$2::uuid AND m.sender_id<>$1::uuid AND m.deleted_at IS NULL AND mr.delivered_at IS NULL`, userID, conversationID); err != nil {
		return nil, err
	}
	if limit < 1 || limit > 100 {
		limit = 50
	}
	query := `SELECT m.id::text,m.conversation_id::text,m.sender_id::text,m.body,m.message_kind,COALESCE(m.client_message_id,''),COALESCE(m.reply_to_message_id::text,''),m.created_at::text,COALESCE((SELECT max(r.delivered_at)::text FROM message_receipts r WHERE r.message_id=m.id AND r.user_id<>$2::uuid),''),COALESCE((SELECT max(r.read_at)::text FROM message_receipts r WHERE r.message_id=m.id AND r.user_id<>$2::uuid),'') FROM messages m WHERE m.conversation_id=$1::uuid AND m.deleted_at IS NULL`
	args := []any{conversationID, userID}
	if before != "" {
		args = append(args, before)
		query += fmt.Sprintf(" AND m.created_at < $%d::timestamptz", len(args))
	}
	args = append(args, limit)
	query += fmt.Sprintf(" ORDER BY m.created_at DESC,m.id DESC LIMIT $%d", len(args))
	rows, err := s.db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]chatMessage, 0)
	for rows.Next() {
		var v chatMessage
		if err := rows.Scan(&v.ID, &v.ConversationID, &v.SenderID, &v.Body, &v.Kind, &v.ClientMessageID, &v.ReplyToMessageID, &v.CreatedAt, &v.DeliveredAt, &v.ReadAt); err != nil {
			return nil, err
		}
		items = append(items, v)
	}
	return items, rows.Err()
}
func (s *postgresChatStore) SendMessage(ctx context.Context, userID, conversationID, clientID, body, replyTo string, now time.Time) (chatMessage, error) {
	if s == nil || s.db == nil {
		return chatMessage{}, errors.New("chat database unavailable")
	}
	if len(body) == 0 || len(body) > 10000 || len(clientID) == 0 || len(clientID) > 100 || (replyTo != "" && !isUUIDString(replyTo)) {
		return chatMessage{}, errChatInvalid
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return chatMessage{}, err
	}
	defer func() { _ = tx.Rollback() }()
	var member bool
	if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM conversation_members WHERE conversation_id=$1::uuid AND user_id=$2::uuid)`, conversationID, userID).Scan(&member); err != nil {
		return chatMessage{}, err
	}
	if !member {
		return chatMessage{}, errChatNotFound
	}
	var blocked bool
	if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM conversations c JOIN conversation_members other_member ON other_member.conversation_id=c.id AND other_member.user_id<>$2::uuid WHERE c.id=$1::uuid AND c.conversation_type='direct' AND (EXISTS (SELECT 1 FROM user_blocks b WHERE (b.blocker_user_id=$2::uuid AND b.blocked_user_id=other_member.user_id) OR (b.blocker_user_id=other_member.user_id AND b.blocked_user_id=$2::uuid)) OR EXISTS (SELECT 1 FROM user_privacy_settings ps WHERE ps.user_id=other_member.user_id AND ps.allow_direct_messages='nobody')) )`, conversationID, userID).Scan(&blocked); err != nil {
		return chatMessage{}, err
	}
	if blocked {
		return chatMessage{}, errChatBlocked
	}
	if replyTo != "" {
		var replyExists bool
		if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM messages WHERE id=$1::uuid AND conversation_id=$2::uuid AND deleted_at IS NULL)`, replyTo, conversationID).Scan(&replyExists); err != nil {
			return chatMessage{}, err
		}
		if !replyExists {
			return chatMessage{}, errChatInvalid
		}
	}
	var msg chatMessage
	err = tx.QueryRowContext(ctx, `
 INSERT INTO messages(conversation_id,sender_id,body,message_kind,client_message_id,reply_to_message_id,created_at)
 VALUES($1::uuid,$2::uuid,$3,'text',$4,NULLIF($5,'')::uuid,$6)
 ON CONFLICT(sender_id,client_message_id) WHERE client_message_id IS NOT NULL DO NOTHING
 RETURNING id::text,conversation_id::text,sender_id::text,body,message_kind,client_message_id,COALESCE(reply_to_message_id::text,''),created_at::text
 `, conversationID, userID, body, clientID, replyTo, now).Scan(&msg.ID, &msg.ConversationID, &msg.SenderID, &msg.Body, &msg.Kind, &msg.ClientMessageID, &msg.ReplyToMessageID, &msg.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		err = tx.QueryRowContext(ctx, `SELECT id::text,conversation_id::text,sender_id::text,body,message_kind,client_message_id,COALESCE(reply_to_message_id::text,''),created_at::text FROM messages WHERE sender_id=$1::uuid AND client_message_id=$2`, userID, clientID).Scan(&msg.ID, &msg.ConversationID, &msg.SenderID, &msg.Body, &msg.Kind, &msg.ClientMessageID, &msg.ReplyToMessageID, &msg.CreatedAt)
		if err != nil {
			return chatMessage{}, err
		}
		if msg.ConversationID != conversationID || msg.Body != body || msg.ReplyToMessageID != replyTo {
			return chatMessage{}, errChatIdempotencyConflict
		}
	} else if err != nil {
		return chatMessage{}, err
	} else {
		_, err = tx.ExecContext(ctx, `INSERT INTO message_receipts(message_id,user_id) SELECT $1::uuid,cm.user_id FROM conversation_members cm WHERE cm.conversation_id=$2::uuid AND cm.user_id<>$3::uuid ON CONFLICT DO NOTHING`, msg.ID, conversationID, userID)
		if err != nil {
			return chatMessage{}, err
		}
		_, err = tx.ExecContext(ctx, `
   INSERT INTO notification_outbox(event_type,recipient_user_id,message_id,payload)
   SELECT 'chat.message',cm.user_id,$1::uuid,
          jsonb_build_object('conversation_id',$2::text,'sender_id',$3::text,'preview','Новое сообщение')
   FROM conversation_members cm
   LEFT JOIN user_notification_preferences np ON np.user_id=cm.user_id
   WHERE cm.conversation_id=$2::uuid AND cm.user_id<>$3::uuid
     AND cm.is_muted=false AND COALESCE(np.messages_enabled,true)=true
   ON CONFLICT(message_id,recipient_user_id) WHERE message_id IS NOT NULL DO NOTHING
  `, msg.ID, conversationID, userID)
		if err != nil {
			return chatMessage{}, err
		}
	}
	if err = tx.Commit(); err != nil {
		return chatMessage{}, err
	}
	return msg, nil
}
func (s *postgresChatStore) MarkRead(ctx context.Context, userID, conversationID string, now time.Time) error {
	if s == nil || s.db == nil {
		return errors.New("chat database unavailable")
	}
	result, err := s.db.ExecContext(ctx, `UPDATE conversation_members SET last_read_at=$3 WHERE conversation_id=$1::uuid AND user_id=$2::uuid`, conversationID, userID, now)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errChatNotFound
	}
	_, err = s.db.ExecContext(ctx, `UPDATE message_receipts mr SET delivered_at=COALESCE(mr.delivered_at,$3),read_at=COALESCE(mr.read_at,$3) FROM messages m WHERE mr.message_id=m.id AND mr.user_id=$2::uuid AND m.conversation_id=$1::uuid AND m.sender_id<>$2::uuid`, conversationID, userID, now)
	return err
}

func (s *postgresChatStore) CreateGroup(ctx context.Context, creatorID, title string, requestedMembers []string) (string, error) {
	if s == nil || s.db == nil {
		return "", errors.New("chat database unavailable")
	}
	title = strings.TrimSpace(title)
	if title == "" || len(title) > 120 || len(requestedMembers) < 1 || len(requestedMembers) > 99 {
		return "", errChatInvalid
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback() }()
	members := make([]string, 0, len(requestedMembers))
	seen := map[string]bool{creatorID: true}
	for _, requested := range requestedMembers {
		requested = strings.TrimSpace(requested)
		if requested == "" {
			return "", errChatInvalid
		}
		memberID := requested
		if !isUUIDString(memberID) {
			if !profileUsernamePattern.MatchString(strings.ToLower(memberID)) {
				return "", errChatInvalid
			}
			err = tx.QueryRowContext(ctx, `SELECT p.user_id::text FROM user_profiles p JOIN users u ON u.id=p.user_id
    WHERE lower(p.username)=$1 AND p.searchable_by_username=true AND p.profile_visibility='public' AND u.status='active'`, strings.ToLower(memberID)).Scan(&memberID)
			if errors.Is(err, sql.ErrNoRows) {
				return "", errChatNotFound
			}
			if err != nil {
				return "", err
			}
		}
		if seen[memberID] {
			return "", errChatInvalid
		}
		seen[memberID] = true
		var active bool
		if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM users WHERE id=$1::uuid AND status='active')`, memberID).Scan(&active); err != nil {
			return "", err
		}
		if !active {
			return "", errChatNotFound
		}
		var blocked bool
		if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM user_blocks WHERE (blocker_user_id=$1::uuid AND blocked_user_id=$2::uuid) OR (blocker_user_id=$2::uuid AND blocked_user_id=$1::uuid))`, creatorID, memberID).Scan(&blocked); err != nil {
			return "", err
		}
		if blocked {
			return "", errChatBlocked
		}
		members = append(members, memberID)
	}
	var creatorActive bool
	if err = tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM users WHERE id=$1::uuid AND status='active')`, creatorID).Scan(&creatorActive); err != nil {
		return "", err
	}
	if !creatorActive {
		return "", errChatNotFound
	}
	var conversationID string
	if err = tx.QueryRowContext(ctx, `INSERT INTO conversations(conversation_type,title,created_by) VALUES('group',$1,$2::uuid) RETURNING id::text`, title, creatorID).Scan(&conversationID); err != nil {
		return "", err
	}
	if _, err = tx.ExecContext(ctx, `INSERT INTO conversation_members(conversation_id,user_id,role) VALUES($1::uuid,$2::uuid,'owner')`, conversationID, creatorID); err != nil {
		return "", err
	}
	for _, memberID := range members {
		if _, err = tx.ExecContext(ctx, `INSERT INTO conversation_members(conversation_id,user_id,role) VALUES($1::uuid,$2::uuid,'member')`, conversationID, memberID); err != nil {
			return "", err
		}
	}
	if err = tx.Commit(); err != nil {
		return "", err
	}
	return conversationID, nil
}

func validChatReaction(value string) bool {
	switch value {
	case "👍", "❤️", "😂", "😮", "😢", "👏", "🔥":
		return true
	default:
		return false
	}
}

func (s *postgresChatStore) SetReaction(ctx context.Context, userID, conversationID, messageID, reaction string, enabled bool) error {
	if s == nil || s.db == nil {
		return errors.New("chat database unavailable")
	}
	if !isUUIDString(conversationID) || !isUUIDString(messageID) || !validChatReaction(reaction) {
		return errChatInvalid
	}
	var member bool
	err := s.db.QueryRowContext(ctx, `SELECT EXISTS(
  SELECT 1 FROM conversation_members cm
  JOIN messages m ON m.conversation_id=cm.conversation_id
  WHERE cm.conversation_id=$1::uuid AND cm.user_id=$2::uuid AND m.id=$3::uuid AND m.deleted_at IS NULL
 )`, conversationID, userID, messageID).Scan(&member)
	if err != nil {
		return err
	}
	if !member {
		return errChatNotFound
	}
	if enabled {
		_, err = s.db.ExecContext(ctx, `INSERT INTO message_reactions(message_id,user_id,reaction)
   VALUES($1::uuid,$2::uuid,$3) ON CONFLICT(message_id,user_id,reaction) DO NOTHING`, messageID, userID, reaction)
	} else {
		_, err = s.db.ExecContext(ctx, `DELETE FROM message_reactions WHERE message_id=$1::uuid AND user_id=$2::uuid AND reaction=$3`, messageID, userID, reaction)
	}
	return err
}

func (s *postgresChatStore) EditMessage(ctx context.Context, userID, conversationID, messageID, body string, now time.Time) error {
	if s == nil || s.db == nil {
		return errors.New("chat database unavailable")
	}
	body = strings.TrimSpace(body)
	if !isUUIDString(conversationID) || !isUUIDString(messageID) || len(body) == 0 || len(body) > 10000 {
		return errChatInvalid
	}
	result, err := s.db.ExecContext(ctx, `UPDATE messages m SET body=$4,edited_at=$5
  WHERE m.id=$1::uuid AND m.conversation_id=$2::uuid AND m.sender_id=$3::uuid
   AND m.deleted_at IS NULL
   AND EXISTS(SELECT 1 FROM conversation_members cm WHERE cm.conversation_id=m.conversation_id AND cm.user_id=$3::uuid)`,
		messageID, conversationID, userID, body, now)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errChatNotFound
	}
	return nil
}
func (s *postgresChatStore) DeleteMessage(ctx context.Context, userID, conversationID, messageID string, now time.Time) error {
	if s == nil || s.db == nil {
		return errors.New("chat database unavailable")
	}
	if !isUUIDString(conversationID) || !isUUIDString(messageID) {
		return errChatInvalid
	}
	result, err := s.db.ExecContext(ctx, `UPDATE messages m SET deleted_at=$4,body='Сообщение удалено'
  WHERE m.id=$1::uuid AND m.conversation_id=$2::uuid AND m.sender_id=$3::uuid
   AND m.deleted_at IS NULL
   AND EXISTS(SELECT 1 FROM conversation_members cm WHERE cm.conversation_id=m.conversation_id AND cm.user_id=$3::uuid)`,
		messageID, conversationID, userID, now)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errChatNotFound
	}
	_, err = s.db.ExecContext(ctx, `DELETE FROM message_reactions WHERE message_id=$1::uuid`, messageID)
	return err
}
