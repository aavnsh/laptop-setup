#!/bin/bash
set -e

# Configuration
PROJECT_DIR="$HOME/projects/erp-platform"
WORKSPACE_NAME="Veda 01"
AI_WORKSPACE_NAME="Veda-Claude"

echo "🚀 Booting up project environment in cmux..."

# -------------------------------------------------------------
# STEP 1: Create the Main Services Workspace
# -------------------------------------------------------------
# Create a fresh workspace and immediately target its directory
cmux workspace create --cwd "$PROJECT_DIR"
cmux rename-workspace "$WORKSPACE_NAME"

# Surface 1 (The initial pane): Launch the Database Docker
# cmux send "docker compose up db"
cmux send "just few"
cmux send-key enter

# Split pane down for Backend API
cmux new-split down
sleep 0.5  # Brief pause to let the pane initialize
cmux send "cd $PROJECT_DIR && just fec"
cmux send-key enter

# Split pane right for Background Workers
cmux new-split right
sleep 0.5
cmux send "cd $PROJECT_DIR && just be"
cmux send-key enter

cmux new-split down
sleep 0.5  # Brief pause to let the pane initialize
cmux send "cd $PROJECT_DIR && mailpit"
cmux send-key enter

# Create a whole new tab (surface) inside this workspace for the Frontend
cmux new-surface
sleep 0.5
cmux send "cd $PROJECT_DIR && echo 'new surface'"
cmux send-key enter

# -------------------------------------------------------------
# STEP 2: Create a Dedicated Workspace for Claude Code
# -------------------------------------------------------------
# This keeps your AI context completely separate from service logs
cmux new-workspace --cwd "$PROJECT_DIR"
cmux rename-workspace "$AI_WORKSPACE_NAME"

# Launch Claude Code
cmux send "claude"
cmux send-key enter

# Split right for a secondary prompt pane or git logs
# cmux new-split right

echo "✅ Environment launched successfully!"
cmux notify --title "$WORKSPACE_NAME" --body "Services and Claude are ready to go!"
