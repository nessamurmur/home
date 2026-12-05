# review_added_doc_lines reads added documentation lines on stdin.
# Each record is path:line:text. One record per added line.
# A path counts when it ends in .md, sits under docs/, or is named AGENTS.md.
# Exit 0 passes the push. Exit 1 blocks it.
# On a block, print one path:line:rule line per hit.
# The body stays empty until a later check fills it in.
review_added_doc_lines() {
  cat >/dev/null
  return 0
}
