package main

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"errors"
	"fmt"
	"strconv"
	"strings"

	"golang.org/x/crypto/argon2"
)

const (
	passwordArgonMemory      uint32 = 64 * 1024
	passwordArgonIterations  uint32 = 3
	passwordArgonParallelism uint8  = 2
	passwordSaltLength              = 16
	passwordKeyLength               = 32
)

var errInvalidPasswordHash = errors.New("invalid password hash")

// hashPassword uses Argon2id with a fresh cryptographically-random salt.
// The encoded format stores parameters so they can be upgraded over time.
func hashPassword(password string) (string, error) {
	if len(password) < 12 || len(password) > 1024 {
		return "", errors.New("password length must be between 12 and 1024 bytes")
	}

	salt := make([]byte, passwordSaltLength)
	if _, err := rand.Read(salt); err != nil {
		return "", fmt.Errorf("generate password salt: %w", err)
	}

	hash := argon2.IDKey([]byte(password), salt, passwordArgonIterations, passwordArgonMemory, passwordArgonParallelism, passwordKeyLength)
	encode := base64.RawStdEncoding
	return fmt.Sprintf("$argon2id$v=19$m=%d,t=%d,p=%d$%s$%s",
		passwordArgonMemory, passwordArgonIterations, passwordArgonParallelism,
		encode.EncodeToString(salt), encode.EncodeToString(hash)), nil
}

// verifyPasswordHash rejects unreasonable encoded parameters before allocating
// memory, preventing attacker-controlled hashes from causing resource exhaustion.
func verifyPasswordHash(password, encoded string) (bool, error) {
	parts := strings.Split(encoded, "$")
	if len(parts) != 6 || parts[1] != "argon2id" || parts[2] != "v=19" {
		return false, errInvalidPasswordHash
	}

	var memory, iterations uint64
	var parallelism uint64
	for _, parameter := range strings.Split(parts[3], ",") {
		pair := strings.SplitN(parameter, "=", 2)
		if len(pair) != 2 {
			return false, errInvalidPasswordHash
		}
		value, err := strconv.ParseUint(pair[1], 10, 32)
		if err != nil {
			return false, errInvalidPasswordHash
		}
		switch pair[0] {
		case "m":
			memory = value
		case "t":
			iterations = value
		case "p":
			parallelism = value
		default:
			return false, errInvalidPasswordHash
		}
	}
	// Bound verification costs to the supported policy; hashes with weaker
	// settings must be upgraded separately rather than silently accepted.
	if memory != uint64(passwordArgonMemory) ||
		iterations != uint64(passwordArgonIterations) ||
		parallelism != uint64(passwordArgonParallelism) {
		return false, errInvalidPasswordHash
	}

	encode := base64.RawStdEncoding
	salt, err := encode.DecodeString(parts[4])
	if err != nil || len(salt) != passwordSaltLength {
		return false, errInvalidPasswordHash
	}
	expected, err := encode.DecodeString(parts[5])
	if err != nil || len(expected) != passwordKeyLength {
		return false, errInvalidPasswordHash
	}
	actual := argon2.IDKey([]byte(password), salt, uint32(iterations), uint32(memory), uint8(parallelism), uint32(len(expected)))
	return subtle.ConstantTimeCompare(actual, expected) == 1, nil
}
