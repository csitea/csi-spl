package store

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

// Spec 186 7.1.9 (rdb 0356, SPL-7064): a topic's Free up resources request.

// TestTopicFreeRequest: a request is stored with its scope, who and when; a
// later one overwrites it; another topic and another workspace read none;
// a bad id, actor or scope is refused before any write.
func TestTopicFreeRequest(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid, other := newTenant(t, s), newTenant(t, s)
			fs := s.(TopicFreeStore)
			T, U := uuid4(), uuid4()
			if _, ok, err := fs.TopicFreeRequest(ctx, tid, T); err != nil || ok {
				t.Fatalf("no request yet: ok=%v err=%v", ok, err)
			}
			f, err := fs.SetTopicFree(ctx, tid, strings.ToUpper(T), TopicFreeLanes, "HUM-10", now)
			if err != nil {
				t.Fatal(err)
			}
			if f.TaskID != T || f.Scope != TopicFreeLanes || f.RequestedBy != "HUM-10" || !f.RequestedAt.Equal(now) {
				t.Fatalf("stored %+v", f)
			}
			got, ok, err := fs.TopicFreeRequest(ctx, tid, T)
			if err != nil || !ok || got.Scope != TopicFreeLanes || !got.RequestedAt.Equal(now) {
				t.Fatalf("read back: %+v ok=%v err=%v", got, ok, err)
			}
			later := now.Add(time.Minute)
			if _, err := fs.SetTopicFree(ctx, tid, T, TopicFreeAll, "HUM-11", later); err != nil {
				t.Fatal(err)
			}
			if got, _, _ = fs.TopicFreeRequest(ctx, tid, T); got.Scope != TopicFreeAll || got.RequestedBy != "HUM-11" || !got.RequestedAt.Equal(later) {
				t.Fatalf("a later request must overwrite: %+v", got)
			}
			for _, c := range []struct{ tenant, task string }{{tid, U}, {other, T}, {tid, "not-a-uuid"}} {
				if _, ok, err := fs.TopicFreeRequest(ctx, c.tenant, c.task); err != nil || ok {
					t.Fatalf("%s/%s must read none: ok=%v err=%v", c.tenant, c.task, ok, err)
				}
			}
			for _, c := range []struct {
				task, scope, by string
				want            error
			}{{"x", TopicFreeAll, "HUM-1", ErrBadTopicTask}, {U, "some", "HUM-1", ErrBadTopicFree},
				{U, TopicFreeAll, "", ErrBadTopicFree}, {U, TopicFreeAll, strings.Repeat("h", 65), ErrBadTopicFree}} {
				if _, err := fs.SetTopicFree(ctx, tid, c.task, c.scope, c.by, now); !errors.Is(err, c.want) {
					t.Fatalf("%+v: want %v, got %v", c, c.want, err)
				}
			}
			if _, ok, _ := fs.TopicFreeRequest(ctx, tid, U); ok {
				t.Fatal("a refused request must write nothing")
			}
			if _, err := fs.SetTopicFree(ctx, "no-such-ws", U, TopicFreeAll, "HUM-1", now); err == nil {
				t.Fatal("an unknown workspace must be refused")
			}
		})
	}
}
