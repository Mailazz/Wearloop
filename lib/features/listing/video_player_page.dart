import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';

class VideoPlayerPage extends StatefulWidget {
  final String url;
  const VideoPlayerPage({super.key, required this.url});
  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final VideoPlayerController _c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
  bool _ready = false;
  bool _err = false;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _c.play();
      _c.setLooping(true);
    }).catchError((_) {
      if (mounted) setState(() => _err = true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(children: [
            Center(
              child: _err
                  ? Text('Could not play this video.', style: ts(13, color: Colors.white))
                  : !_ready
                      ? const CircularProgressIndicator(color: Colors.white)
                      : GestureDetector(
                          onTap: () => setState(() => _c.value.isPlaying ? _c.pause() : _c.play()),
                          child: AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c)),
                        ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: IconButton(
                  onPressed: () => Navigator.pop(context), icon: const Icon(VI.close, color: Colors.white, size: 26)),
            ),
          ]),
        ),
      );
}
