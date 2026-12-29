function filecopy
    if test (count $argv) -eq 0
        echo "Usage: filecopy <file> [file ...]"
        return 1
    end

    set -l abs_paths
    for f in $argv
        if test -f "$f"
            set -a abs_paths (realpath "$f")
        else
            echo "Error: File '$f' not found."
            return 1
        end
    end

    # Write all files to the clipboard via NSPasteboard (supports multiple files)
    osascript -l JavaScript -e '
        function run(argv) {
            ObjC.import("AppKit");
            const pb = $.NSPasteboard.generalPasteboard;
            pb.clearContents;
            const urls = $.NSMutableArray.array;
            argv.forEach(p => urls.addObject($.NSURL.fileURLWithPath(p)));
            pb.writeObjects(urls);
            // Keep the process alive briefly; otherwise only the first item persists
            delay(0.2);
        }' $abs_paths >/dev/null

    echo "Copied "(count $abs_paths)" file(s) to clipboard: $argv"
end
