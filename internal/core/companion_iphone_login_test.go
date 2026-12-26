package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"douyin/internal/companion"
	"douyin/internal/dy"
)

func TestCompanionImportKeepsIPhoneLocalDouyinLogin(t *testing.T) {
	for _, tc := range []struct {
		name, platform            string
		local, incoming, preserve bool
	}{
		{"ios refresh", "ios", true, true, true},
		{"ios stale cleanup", "ios", true, false, true},
		{"ios companion login", "ios", false, true, false},
		{"android unchanged", "android", true, true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := newTVBoxImportCore(t)
			const login = "Douyin/cookies.json"
			file := filepath.Join(c.env.profileDir, "cookies.json")
			local, err := json.Marshal([]dy.Cookie{{Name: "sessionid", Value: "fixture-phone", LocalWeb: tc.local}})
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
			_, _, _, _, err = c.importFilesForPlatform(tc.platform, incoming, companionDesktopSettings{}, stale, false, false)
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
