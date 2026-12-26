#!/bin/sh
# /etc/profile.d/welcome.sh — shown on every login

cat << 'WELCOME'
╔════════════════════════════════════════════════════════════════╗
║                      OpenCode Live                              ║
║         Minimal Linux for AI-Assisted Development               ║
╠════════════════════════════════════════════════════════════════╣
║  User:     opencode  (password: opencode)                       ║
║  Root:     root        (password: root)                         ║
║                                                                  ║
║  OpenCode:   opencode                                           ║
║  llama.cpp:  llama-server / llama-cli                           ║
║                                                                  ║
║  Start local LLM:   start-llama                                 ║
║  Pull a model:      opencode-model-pull                         ║
║  Install to disk:   opencode-install                            ║
║                                                                  ║
║  TTYs: Ctrl+Alt+F1..F6                                          ║
║  NOTE: live session is ephemeral — changes are lost on reboot.  ║
║        Run 'opencode-install' to persist to disk.               ║
╚════════════════════════════════════════════════════════════════╝
WELCOME
