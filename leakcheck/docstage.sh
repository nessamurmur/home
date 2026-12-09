# review_added_doc_lines reads added documentation lines on stdin.
# Each record is path:line:text. One record per added line.
# A path counts when it ends in .md, sits under docs/, or is named AGENTS.md.
# A commit message arrives as commit:<sha>:text, one record per paragraph.
# It blocks a private checkout path and an internal ledger reference.
# scan.sh calls it for this checkout only.
# Exit 0 passes the push. Exit 1 blocks it.
# On a block, print one path:line:rule line per hit.

public_context_rules() {
  local text=$1
  # Trailing punctuation may follow projects, but not a longer directory name.
  local path_re='~/[A-Za-z0-9][A-Za-z0-9._-]*/projects[._-]*([^A-Za-z0-9._-]|$)'
  local phrase_re='(^|[^[:alnum:]])decision[[:space:]]+ledger([^[:alnum:]]|$)'
  local id_re='(^|[^A-Za-z0-9_])[A-Z]-[0-9]+([^A-Za-z0-9_]|$)'
  local ledger=0
  if [[ $text =~ $path_re ]]; then
    printf '%s\n' private-checkout
  fi
  shopt -s nocasematch
  if [[ $text =~ $phrase_re ]]; then
    ledger=1
  fi
  shopt -u nocasematch
  if [[ $text =~ $id_re ]]; then
    ledger=1
  fi
  if [[ $ledger -eq 1 ]]; then
    printf '%s\n' decision-ledger
  fi
}

review_added_doc_lines() {
  local line path rest n text rule status=0
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z $line ]] && continue
    path=${line%%:*}
    rest=${line#*:}
    n=${rest%%:*}
    text=${rest#*:}
    while IFS= read -r rule; do
      [[ -z $rule ]] && continue
      printf '%s:%s:%s\n' "$path" "$n" "$rule"
      status=1
    done < <(public_context_rules "$text")
  done
  return "$status"
}
