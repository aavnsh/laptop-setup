alias_browser() {
    # 1. Capture the raw alias output into a temporary variable or file
    # Replace 'YOUR_COMMAND_HERE' with whatever command gives you that text block
    local raw_output
    raw_output=$(dot aliases list)

    # 2. Extract distinct filenames, clean them up, and let the user pick one via fzf
    local selected_file
    selected_file=$(echo "$raw_output" | \
        awk -F':' '{print $1}' | \
        awk '{print $NF}' | \
        sort -u | \
        fzf --header="Select a file to view its aliases:")

    # If the user canceled fzf, exit gracefully
    if [ -z "$selected_file" ]; then
        echo "No file selected."
        return 0
    fi

    # 3. Filter the original output to show only the lines matching the selected file
    echo -e "\n--- Aliases defined in: $selected_file ---\n"
    echo "$raw_output" | grep "$selected_file:" | awk -F"$selected_file:" '{print $1}'
}

alias_browser
