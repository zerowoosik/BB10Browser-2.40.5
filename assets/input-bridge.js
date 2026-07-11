(function () {
    'use strict';

    if (window.__bb10InputBridgeInstalled)
        return;
    window.__bb10InputBridgeInstalled = true;

    var COMMAND = '__bb10InputBridgeCommand';
    var RESULT = '__bb10InputBridgeResult';
    var seen = {};
    var pending = {};
    var preedit = null;
    var isTop = window === window.top;

    function tagName(node) {
        return node && node.tagName ? String(node.tagName).toLowerCase() : 'none';
    }

    function parentElement(node) {
        if (!node)
            return null;
        return node.nodeType === 1 ? node : node.parentElement;
    }

    function editableFrom(node) {
        var current = parentElement(node);
        while (current && current !== document.documentElement) {
            var tag = tagName(current);
            if ((tag === 'input' || tag === 'textarea') &&
                    !current.disabled && !current.readOnly)
                return current;
            if (current.isContentEditable)
                return current;
            current = current.parentElement;
        }
        return null;
    }

    function deepestActiveElement() {
        var active = document.activeElement;
        var next;
        while (active && active.shadowRoot) {
            next = active.shadowRoot.activeElement;
            if (!next || next === active)
                break;
            active = next;
        }
        return active;
    }

    function currentEditable() {
        var target = editableFrom(deepestActiveElement());
        var selection;
        if (target)
            return target;
        try {
            selection = window.getSelection && window.getSelection();
            if (selection && selection.rangeCount)
                return editableFrom(selection.anchorNode);
        } catch (error) {
        }
        return null;
    }

    function editorKind(target) {
        var tag = tagName(target);
        return tag === 'input' || tag === 'textarea' ? 'basic' : 'rich';
    }

    function dispatch(target, type, inputType, data) {
        var event;
        if (!target)
            return;
        try {
            if (type.indexOf('composition') === 0 && window.CompositionEvent)
                event = new CompositionEvent(type, { bubbles: true, data: data || '' });
            else if ((type === 'input' || type === 'beforeinput') && window.InputEvent)
                event = new InputEvent(type, {
                    bubbles: true,
                    cancelable: type === 'beforeinput',
                    inputType: inputType || '',
                    data: data === undefined ? null : data
                });
        } catch (error) {
            event = null;
        }
        if (!event) {
            event = document.createEvent('Event');
            event.initEvent(type, true, type === 'beforeinput');
        }
        target.dispatchEvent(event);
    }

    function nativeValueSetter(target, value) {
        var tag = tagName(target);
        var proto = tag === 'textarea' ? window.HTMLTextAreaElement && HTMLTextAreaElement.prototype :
            window.HTMLInputElement && HTMLInputElement.prototype;
        var descriptor = proto && Object.getOwnPropertyDescriptor(proto, 'value');
        if (descriptor && descriptor.set)
            descriptor.set.call(target, value);
        else
            target.value = value;
    }

    function replaceInputRange(target, start, end, text, inputType) {
        var value = String(target.value || '');
        var next = value.slice(0, start) + text + value.slice(end);
        dispatch(target, 'beforeinput', inputType, text);
        nativeValueSetter(target, next);
        try {
            target.setSelectionRange(start + text.length, start + text.length);
        } catch (error) {
        }
        dispatch(target, 'input', inputType, text);
        return { start: start, end: start + text.length };
    }

    function rangeInside(target) {
        var selection = window.getSelection && window.getSelection();
        var range;
        if (!selection)
            return null;
        if (selection.rangeCount) {
            range = selection.getRangeAt(0);
            if (target.contains(range.commonAncestorContainer))
                return range;
        }
        range = document.createRange();
        range.selectNodeContents(target);
        range.collapse(false);
        selection.removeAllRanges();
        selection.addRange(range);
        return range;
    }

    function placeAfter(node) {
        var selection = window.getSelection && window.getSelection();
        var range;
        if (!selection || !node || !node.parentNode)
            return;
        range = document.createRange();
        range.setStartAfter(node);
        range.collapse(true);
        selection.removeAllRanges();
        selection.addRange(range);
    }

    function clearPreedit(removeText) {
        var state = preedit;
        var range;
        if (!state)
            return;
        preedit = null;
        if (state.kind === 'input') {
            if (removeText && state.target && document.contains(state.target))
                replaceInputRange(state.target, state.start, state.end, '', 'deleteCompositionText');
            if (state.target)
                dispatch(state.target, 'compositionend', '', '');
            return;
        }
        if (state.span && state.span.parentNode) {
            if (removeText)
                state.span.parentNode.removeChild(state.span);
            else {
                range = document.createTextNode(state.span.textContent || '');
                state.span.parentNode.replaceChild(range, state.span);
                placeAfter(range);
            }
        }
        if (state.target)
            dispatch(state.target, 'compositionend', '', '');
    }

    function updatePreeditInput(target, text) {
        var start;
        var end;
        var replacement;
        if (preedit && preedit.kind === 'input' && preedit.target === target) {
            start = preedit.start;
            end = preedit.end;
        } else {
            clearPreedit(false);
            start = typeof target.selectionStart === 'number' ? target.selectionStart : String(target.value || '').length;
            end = typeof target.selectionEnd === 'number' ? target.selectionEnd : start;
            dispatch(target, 'compositionstart', '', '');
        }
        replacement = replaceInputRange(target, start, end, text, 'insertCompositionText');
        if (!text) {
            preedit = null;
            dispatch(target, 'compositionend', '', '');
            return true;
        }
        preedit = {
            kind: 'input',
            target: target,
            start: replacement.start,
            end: replacement.end
        };
        dispatch(target, 'compositionupdate', '', text);
        return true;
    }

    function updatePreeditRich(target, text) {
        var range;
        var span;
        if (preedit && preedit.kind === 'rich' && preedit.target === target &&
                preedit.span && preedit.span.parentNode) {
            if (!text) {
                clearPreedit(true);
                return true;
            }
            preedit.span.textContent = text;
            placeAfter(preedit.span);
            dispatch(target, 'compositionupdate', '', text);
            dispatch(target, 'input', 'insertCompositionText', text);
            return true;
        }

        clearPreedit(false);
        if (!text)
            return true;
        range = rangeInside(target);
        if (!range)
            return false;
        range.deleteContents();
        span = document.createElement('span');
        span.setAttribute('data-bb10-preedit', '1');
        span.style.textDecoration = 'underline';
        span.style.textDecorationColor = 'currentColor';
        span.style.textUnderlinePosition = 'under';
        span.textContent = text;
        range.insertNode(span);
        preedit = { kind: 'rich', target: target, span: span };
        placeAfter(span);
        dispatch(target, 'compositionstart', '', '');
        dispatch(target, 'compositionupdate', '', text);
        dispatch(target, 'input', 'insertCompositionText', text);
        return true;
    }

    function updatePreedit(target, text) {
        var tag = tagName(target);
        if (tag === 'input' || tag === 'textarea')
            return updatePreeditInput(target, text);
        return updatePreeditRich(target, text);
    }

    function commitText(target, text) {
        var tag = tagName(target);
        var range;
        var node;
        if (preedit && preedit.target === target) {
            if (preedit.kind === 'input') {
                replaceInputRange(target, preedit.start, preedit.end, text, 'insertText');
                preedit = null;
                dispatch(target, 'compositionend', '', text);
                return true;
            }
            if (preedit.span && preedit.span.parentNode) {
                node = document.createTextNode(text);
                preedit.span.parentNode.replaceChild(node, preedit.span);
                preedit = null;
                placeAfter(node);
                dispatch(target, 'compositionend', '', text);
                dispatch(target, 'input', 'insertText', text);
                return true;
            }
        }

        if (tag === 'input' || tag === 'textarea') {
            var start = typeof target.selectionStart === 'number' ? target.selectionStart : String(target.value || '').length;
            var end = typeof target.selectionEnd === 'number' ? target.selectionEnd : start;
            replaceInputRange(target, start, end, text, 'insertText');
            return true;
        }
        try {
            if (document.execCommand && document.execCommand('insertText', false, text))
                return true;
        } catch (error) {
        }
        range = rangeInside(target);
        if (!range)
            return false;
        range.deleteContents();
        node = document.createTextNode(text);
        range.insertNode(node);
        placeAfter(node);
        dispatch(target, 'input', 'insertText', text);
        return true;
    }

    function deleteBackward(target) {
        var tag = tagName(target);
        var value;
        var start;
        var end;
        var code;
        if (preedit && preedit.target === target) {
            clearPreedit(true);
            return true;
        }
        if (tag === 'input' || tag === 'textarea') {
            value = String(target.value || '');
            start = typeof target.selectionStart === 'number' ? target.selectionStart : value.length;
            end = typeof target.selectionEnd === 'number' ? target.selectionEnd : start;
            if (start === end && start > 0) {
                start--;
                code = value.charCodeAt(start);
                if (start > 0 && code >= 0xdc00 && code <= 0xdfff &&
                        value.charCodeAt(start - 1) >= 0xd800 && value.charCodeAt(start - 1) <= 0xdbff)
                    start--;
            }
            replaceInputRange(target, start, end, '', 'deleteContentBackward');
            return true;
        }
        try {
            if (document.execCommand && document.execCommand('delete', false, null))
                return true;
        } catch (error) {
        }
        return false;
    }

    function handle(command, target) {
        if (command.op === 'preedit')
            return updatePreedit(target, String(command.text || ''));
        if (command.op === 'commit' || command.op === 'insert')
            return commitText(target, String(command.text || ''));
        if (command.op === 'delete')
            return deleteBackward(target);
        if (command.op === 'clear-preedit') {
            clearPreedit(true);
            return true;
        }
        return false;
    }

    function finishResult(result) {
        var timer = pending[result.id];
        if (timer) {
            clearTimeout(timer);
            delete pending[result.id];
        }
        console.info('BB10_INPUT_RESULT id=' + result.id + ' op=' + result.op +
            ' ok=' + (result.ok ? 1 : 0) + ' kind=' + (result.kind || 'none') +
            ' tag=' + (result.tag || 'none'));
    }

    function sendResult(command, ok, target) {
        var result = {
            marker: RESULT,
            id: command.id,
            op: command.op,
            ok: !!ok,
            kind: target ? editorKind(target) : 'none',
            tag: tagName(target)
        };
        if (isTop)
            finishResult(result);
        else {
            try {
                window.top.postMessage(result, '*');
            } catch (error) {
            }
        }
    }

    function relay(command) {
        var index;
        for (index = 0; index < window.frames.length; index++) {
            try {
                window.frames[index].postMessage(command, '*');
            } catch (error) {
            }
        }
    }

    function reportFocus() {
        var target = currentEditable();
        console.info('BB10_INPUT_FOCUS active=' + (target ? 1 : 0) +
            ' kind=' + (target ? editorKind(target) : 'none') +
            ' tag=' + tagName(target));
    }

    window.addEventListener('message', function (event) {
        var message = event.data;
        var target;
        var ok;
        if (!message)
            return;
        if (message.marker === RESULT && isTop) {
            finishResult(message);
            return;
        }
        if (message.marker !== COMMAND || !message.id || seen[message.id])
            return;
        seen[message.id] = true;
        if (isTop) {
            pending[message.id] = setTimeout(function () {
                if (!pending[message.id])
                    return;
                delete pending[message.id];
                finishResult({ id: message.id, op: message.op, ok: false, kind: 'none', tag: 'none' });
            }, 350);
        }
        target = currentEditable();
        ok = !!target && (!document.hasFocus || document.hasFocus()) && handle(message, target);
        if (ok)
            sendResult(message, true, target);
        else
            relay(message);
    }, false);

    document.addEventListener('focusin', function () {
        setTimeout(reportFocus, 0);
    }, true);
    document.addEventListener('focusout', function () {
        setTimeout(reportFocus, 0);
    }, true);
    setTimeout(reportFocus, 0);
})();
