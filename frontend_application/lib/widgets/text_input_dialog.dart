import 'package:flutter/material.dart';

class TextInputDialog extends StatefulWidget {
  final String title;
  final String? description;
  final String? labelText;
  final String? hintText;
  final String confirmText;
  final Color? confirmColor;
  final int maxLines;
  final bool autofocus;
  final int minLength;
  final int? maxLength;
  final Key? fieldKey;
  final Key? confirmKey;

  const TextInputDialog({
    Key? key,
    required this.title,
    this.description,
    this.labelText,
    this.hintText,
    this.confirmText = 'Confirm',
    this.confirmColor,
    this.maxLines = 4,
    this.autofocus = true,
    this.minLength = 1,
    this.maxLength,
    this.fieldKey,
    this.confirmKey,
  }) : super(key: key);

  static Future<String?> show({
    required BuildContext context,
    required String title,
    String? description,
    String? labelText,
    String? hintText,
    String confirmText = 'Confirm',
    Color? confirmColor,
    int maxLines = 4,
    bool autofocus = true,
    int minLength = 1,
    int? maxLength,
    Key? fieldKey,
    Key? confirmKey,
  }) {
    return showDialog<String>(
      context: context,
      builder: (context) => TextInputDialog(
        title: title,
        description: description,
        labelText: labelText,
        hintText: hintText,
        confirmText: confirmText,
        confirmColor: confirmColor,
        maxLines: maxLines,
        autofocus: autofocus,
        minLength: minLength,
        maxLength: maxLength,
        fieldKey: fieldKey,
        confirmKey: confirmKey,
      ),
    );
  }

  @override
  State<TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<TextInputDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.length < widget.minLength) {
      setState(() {
        _errorText = widget.minLength > 1
            ? 'Please enter at least ${widget.minLength} characters.'
            : 'Please enter a value.';
      });
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.description != null && widget.description!.isNotEmpty) ...[
              Text(
                widget.description!,
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: widget.fieldKey,
              controller: _controller,
              maxLines: widget.maxLines,
              maxLength: widget.maxLength,
              autofocus: widget.autofocus,
              decoration: InputDecoration(
                labelText: widget.labelText,
                hintText: widget.hintText,
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: widget.confirmKey,
          style: widget.confirmColor != null
              ? ElevatedButton.styleFrom(
                  backgroundColor: widget.confirmColor,
                  foregroundColor: Colors.white,
                )
              : null,
          onPressed: _submit,
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}
