package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"douyin/internal/companion"
	"douyin/internal/dy"
)

func TestCompanionImportKeepsIPhoneLocalDouyinLogin(t *testing.T) {
	for _, tc := range []struct {
		name, platform                   string
		companionOrigin, local, incoming bool
		preserve                         bool
		expires                          int64
	}{
		{"ios refresh", "ios", true, true, true, true, 0},
		{"ios unexpired", "ios", true, true, true, true, time.Now().Add(time.Hour).Unix()},
		{"ios stale cleanup", "ios", true, true, false, true, 0},
		{"ios companion login", "ios", true, false, true, false, 0},
		{"ios expired", "ios", true, true, true, false, 1},
		{"ios explicit restore", "ios", false, true, true, false, 0},
		{"android unchanged", "android", true, true, true, false, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := newTVBoxImportCore(t)
			const login = "Douyin/cookies.json"
			file := filepath.Join(c.env.profileDir, "cookies.json")
			local, err := json.Marshal([]dy.Cookie{{Name: "sessionid", Value: "fixture-phone", LocalWeb: tc.local, Expires: tc.expires}})
			if err != nil {
				t.Fatal(err)
			}
			if err := writeFileAtomic(file, local); err != nil {
				t.Fatal(err)
			}
			other := "Douyin/other.json"
			incoming := []companion.File{{Path: other, Data: []byte(`{}`)}}
			var stale []string
			remote := []byte(`[{"name":"sessionid","value":"fixture-companion"}]`)
			if tc.incoming {
				incoming = append(incoming, companion.File{Path: login, Data: remote})
			} else {
				stale = []string{login}
			}
			_, _, _, _, err = c.importFilesForPlatform(tc.platform, tc.companionOrigin, incoming, companionDesktopSettings{}, stale, false, false)
			if err != nil {
				t.Fatal(err)
			}
			want := remote
			if tc.preserve {
				want = local
			}
			got, err := os.ReadFile(file)
			if err != nil || string(got) != string(want) {
				t.Fatalf("wrong active login after sync: %s, %v", got, err)
			}
			if got, err := os.ReadFile(filepath.Join(c.env.profileDir, "other.json")); err != nil || string(got) != "{}" {
				t.Fatalf("unrelated data not synced: %s, %v", got, err)
			}
		})
	}
}
