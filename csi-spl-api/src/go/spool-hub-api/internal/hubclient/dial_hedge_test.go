package hubclient

import (
	"context"
	"errors"
	"net"
	"sync/atomic"
	"testing"
	"time"
)

// closeConn counts its closes on a channel.
type closeConn struct {
	net.Conn
	closed chan struct{}
}

func (c *closeConn) Close() error { c.closed <- struct{}{}; return nil }

// The first attempt connects late, after the second won: the second is used
// and stays open, the first is closed.
func TestHedgeDialClosesTheLateConnection(t *testing.T) {
	late, won := &closeConn{closed: make(chan struct{}, 1)}, &closeConn{closed: make(chan struct{}, 1)}
	var n atomic.Int32
	got, err := hedgeDial(context.Background(), time.Millisecond, func(ctx context.Context) (net.Conn, error) {
		switch n.Add(1) {
		case 1:
			<-ctx.Done() // ends only when the dial has its winner
			return late, nil
		case 2:
			return won, nil
		}
		<-ctx.Done()
		return nil, ctx.Err()
	})
	if err != nil || got != net.Conn(won) {
		t.Fatalf("got %v, %v; want the second attempt's connection", got, err)
	}
	<-late.closed // a connection left open hangs the test here
	if len(won.closed) != 0 {
		t.Fatal("the connection in use was closed")
	}
}

// The hub is down: the first attempt's error ends the dial at once, also
// while a later attempt still waits; a later attempt's error does not.
func TestHedgeDialFirstErrorEnds(t *testing.T) {
	down, later := errors.New("refused"), errors.New("later")
	var n atomic.Int32
	third := make(chan struct{})
	_, err := hedgeDial(context.Background(), time.Millisecond, func(ctx context.Context) (net.Conn, error) {
		switch n.Add(1) {
		case 1:
			<-third
			return nil, down
		case 2:
			return nil, later
		case 3:
			close(third)
		}
		<-ctx.Done()
		return nil, ctx.Err()
	})
	if !errors.Is(err, down) {
		t.Fatalf("got %v, want the first attempt's error", err)
	}
}
