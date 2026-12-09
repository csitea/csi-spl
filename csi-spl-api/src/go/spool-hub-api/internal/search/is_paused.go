package search

// is:paused (SPL-7627, owner HUM-10 msg 2b82d02a: "add the following search
// `/s is:paused` to find the on-hold issues or paused topics"): a topic a
// topic_pauses row holds (spec 179) and an issue whose status is onhold
// (paused is onhold's input alias, SPL-6895). It searches both sections, so
// an operator-only "is:paused" keeps the issue section (defaultTypes).

// PausedIssueStatus is the stored status is:paused matches: paused as the
// workflow normalizes it (onhold), or paused when no workflow is wired.
func PausedIssueStatus() string {
	if IssueStatusNormalize != nil {
		return IssueStatusNormalize("paused")
	}
	return "paused"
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
