package main

import (
	"context"
	"database/sql"
	"errors"
	"net/url"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"
)

var (
	errProfileNotFound = errors.New("profile not found")
	errProfileInvalid  = errors.New("profile update is invalid")
)
var profileUsernamePattern = regexp.MustCompile("^[a-z0-9_]{3,32}$")

type userProfile struct {
	UserID               string `json:"user_id"`
	Username             string `json:"username"`
	DisplayName          string `json:"display_name"`
	Bio                  string `json:"bio"`
	WebsiteURL           string `json:"website_url,omitempty"`
	AvatarObjectKey      string `json:"avatar_object_key,omitempty"`
	CoverObjectKey       string `json:"cover_object_key,omitempty"`
	ProfileVisibility    string `json:"profile_visibility"`
	SearchableByUsername bool   `json:"searchable_by_username"`
	UpdatedAt            string `json:"updated_at,omitempty"`
}
type profileStore interface {
	GetProfile(context.Context, string) (userProfile, error)
	UpdateProfile(context.Context, string, userProfile, time.Time) (userProfile, error)
}
type postgresProfileStore struct{ db *sql.DB }

func newPostgresProfileStore(db *sql.DB) *postgresProfileStore { return &postgresProfileStore{db: db} }
func (s *postgresProfileStore) GetProfile(ctx context.Context, userID string) (userProfile, error) {
	if s == nil || s.db == nil {
		return userProfile{}, errors.New("profile database unavailable")
	}
	var p userProfile
	var updated time.Time
	err := s.db.QueryRowContext(ctx, `SELECT user_id::text,username,display_name,COALESCE(bio,''),COALESCE(website_url,''),COALESCE(avatar_object_key,''),COALESCE(cover_object_key,''),profile_visibility,searchable_by_username,updated_at FROM user_profiles WHERE user_id=$1::uuid`, userID).Scan(&p.UserID, &p.Username, &p.DisplayName, &p.Bio, &p.WebsiteURL, &p.AvatarObjectKey, &p.CoverObjectKey, &p.ProfileVisibility, &p.SearchableByUsername, &updated)
	if errors.Is(err, sql.ErrNoRows) {
		return userProfile{}, errProfileNotFound
	}
	if err != nil {
		return userProfile{}, err
	}
	p.UpdatedAt = updated.UTC().Format(time.RFC3339Nano)
	return p, nil
}
func (s *postgresProfileStore) UpdateProfile(ctx context.Context, userID string, p userProfile, now time.Time) (userProfile, error) {
	if s == nil || s.db == nil {
		return userProfile{}, errors.New("profile database unavailable")
	}
	p.Username = strings.ToLower(strings.TrimSpace(p.Username))
	p.DisplayName = strings.TrimSpace(p.DisplayName)
	p.Bio = strings.TrimSpace(p.Bio)
	p.WebsiteURL = strings.TrimSpace(p.WebsiteURL)
	if !profileUsernamePattern.MatchString(p.Username) || p.DisplayName == "" || !utf8.ValidString(p.DisplayName) || utf8.RuneCountInString(p.DisplayName) > 80 || !utf8.ValidString(p.Bio) || utf8.RuneCountInString(p.Bio) > 500 {
		return userProfile{}, errProfileInvalid
	}
	if p.ProfileVisibility == "" {
		p.ProfileVisibility = "public"
	}
	if p.ProfileVisibility != "public" && p.ProfileVisibility != "members" && p.ProfileVisibility != "private" {
		return userProfile{}, errProfileInvalid
	}
	if p.WebsiteURL != "" {
		u, err := url.ParseRequestURI(p.WebsiteURL)
		if err != nil || u.Host == "" || (u.Scheme != "https" && u.Scheme != "http") {
			return userProfile{}, errProfileInvalid
		}
	}
	var updated time.Time
	err := s.db.QueryRowContext(ctx, `UPDATE user_profiles SET username=$2,display_name=$3,bio=NULLIF($4,''),website_url=NULLIF($5,''),profile_visibility=$6,searchable_by_username=$7,updated_at=$8 WHERE user_id=$1::uuid RETURNING updated_at`, userID, p.Username, p.DisplayName, p.Bio, p.WebsiteURL, p.ProfileVisibility, p.SearchableByUsername, now).Scan(&updated)
	if errors.Is(err, sql.ErrNoRows) {
		return userProfile{}, errProfileNotFound
	}
	if err != nil {
		return userProfile{}, accountWriteError("update profile", err)
	}
	p.UserID = userID
	p.UpdatedAt = updated.UTC().Format(time.RFC3339Nano)
	return p, nil
}
