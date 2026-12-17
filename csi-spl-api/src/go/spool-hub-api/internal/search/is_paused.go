package search

// is:paused (SPL-7627, owner HUM-10 msg 2b82d02a: "add the following search
// `/s is:paused` to find the on-hold issues or paused topics"): a topic a
// topic_pauses row holds (spec 179) and an issue whose status is paused
// (rdb 0401, SPL-7681) or onhold (the owner's "find the on-hold issues").
// It searches both sections, so an operator-only "is:paused" keeps the
// issue section (defaultTypes).

// IsPausedIssueStatus is whether is:paused matches an issue of status s.
func IsPausedIssueStatus(s string) bool {
	return s == "paused" || s == "onhold"
}

// hasIsPaused reports an is:paused term anywhere (negated too), as
// hasLabelTerm does for label:.
func hasIsPaused(root *Node) bool {
	found := false
	walk(root, func(n *Node) {
		found = found || (n.Kind == Leaf && n.Term.Op == OpIs && n.Term.Enum == "paused")
	})
	return found
}
