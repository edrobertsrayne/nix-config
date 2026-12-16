_: {
  flake.modules.nixos.music-resample = {pkgs, ...}: let
    resample = pkgs.writeShellApplication {
      name = "music-resample";
      runtimeInputs = with pkgs; [ffmpeg findutils coreutils gawk];
      text = ''
        # Sonos cannot play anything above 48 kHz.
        root=/mnt/ssd/music
        # Overlapping 7-day window: a file skipped as too new, or missed on a
        # night thor was off, is caught on a later run without keeping state.
        # The 60 min floor leaves files Lidarr is still importing alone.
        age=(-mtime -7)
        [ "''${1:-}" = "--all" ] && age=()

        converted=0
        failed=0
        while IFS= read -r -d "" f; do
          rate=$(ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate -of csv=p=0 "$f" || true)
          [ -n "$rate" ] && [ "$rate" -le 48000 ] && continue

          tmp="$(dirname "$f")/.$(basename "$f").resample.flac"
          if ffmpeg -v error -nostdin -y -i "$f" -map 0 -map_metadata 0 -c:v copy \
              -af aresample=48000:resampler=soxr:precision=28 \
              -sample_fmt s32 -bits_per_raw_sample 24 -c:a flac -f flac "$tmp" \
            && [ "$(ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate -of csv=p=0 "$tmp")" = 48000 ] \
            && awk -v a="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")" \
                   -v b="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$tmp")" \
                   'BEGIN { d = a - b; exit !(d < 1 && d > -1) }'; then
            chown --reference="$f" "$tmp"
            chmod --reference="$f" "$tmp"
            mv "$tmp" "$f"
            echo "resampled $f (was $rate Hz)"
            converted=$((converted + 1))
          else
            rm -f "$tmp"
            echo "FAILED $f" >&2
            failed=$((failed + 1))
          fi
        done < <(find "$root" -type f -iname '*.flac' "''${age[@]}" -mmin +60 -print0)

        echo "resampled $converted, failed $failed"
        [ "$failed" -eq 0 ]
      '';
    };
  in {
    environment.systemPackages = [resample];

    systemd = {
      services.music-resample = {
        description = "Downsample hi-res FLAC in the music library to 48 kHz";
        unitConfig.RequiresMountsFor = ["/mnt/ssd"];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${resample}/bin/music-resample";
          Nice = 19;
          IOSchedulingClass = "idle";
        };
      };

      timers.music-resample = {
        description = "Nightly hi-res FLAC downsample";
        wantedBy = ["timers.target"];
        timerConfig = {
          # After the nightly auto-upgrade has finished.
          OnCalendar = "05:00";
          Persistent = true;
        };
      };
    };
  };
}
