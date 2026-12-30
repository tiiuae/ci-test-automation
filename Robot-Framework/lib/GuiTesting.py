# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

from evdev import ecodes
from PIL import Image
from pyscreeze import locate, center
from rapidfuzz import fuzz
from robot.libraries.BuiltIn import BuiltIn
import logging
import os
import pytesseract
import shlex
import subprocess
import cv2
import numpy

def locate_image(screenshot, image, confidence):
    logging.info("Searching " + image)
    image_box = locate(image, screenshot, confidence=confidence)
    image_center = center(image_box)
    logging.info(image_box)
    logging.info(image_center)
    image_center_in_mouse_coordinates = convert_resolution(image_center)
    logging.info(image_center_in_mouse_coordinates)
    return image_center_in_mouse_coordinates

def get_data_from_image(image, scale=1, config=''):
    """Read OCR data with optional Tesseract CLI options, e.g. config='--psm 7'."""
    image = Image.open(image)
    image = image.resize((image.width * scale, image.height * scale), Image.BICUBIC)
    data = pytesseract.image_to_data(image, config=config, output_type=pytesseract.Output.DICT)
    logging.info(data)
    return data

def get_text(data: pytesseract.Output.DICT):
    text_list = []
    sentence = []

    for word in data['text']:
        if word == "":
            if sentence:
                text_list.append(' '.join(sentence))
                sentence.clear()
        else:
            sentence.append(word)

    if sentence:
        text_list.append(' '.join(sentence))

    logging.info(text_list)
    return text_list

def text_matches(text, substring_to_find, ignore_case=True, precision=100):
    substring_to_find = substring_to_find.lower() if ignore_case else substring_to_find
    text_to_search = text.lower() if ignore_case else text

    result = fuzz.partial_ratio_alignment(substring_to_find, text_to_search)
    precision = _parse_precision(precision)
    matched_text = text[result.dest_start:result.dest_end]
    logging.info(f"Searching for '{substring_to_find}'; Best match: '{matched_text}'; Score: {result.score}%; Precision: {precision}%.")
    _log_imperfect_text_match(substring_to_find, matched_text, result.score, precision)
    return result.score >= precision, matched_text

def _log_imperfect_text_match(substring_to_find, matched_text, score, precision):
    if precision <= score < 100:  # score is 100 max meaning perfect match, not logged if perfect or not matched
        message =  f"Accepted imperfect OCR match '{matched_text}' for expected text '{substring_to_find}'  with score {score}, allowed precision is {precision}%"
        BuiltIn().set_test_message(message, append=True, separator="\n")

def _normalize_ocr_text(text, ignore_case=True):
    text = ''.join(char for char in text if char.isalnum())
    return text.casefold() if ignore_case else text

def _get_ocr_words(data):
    # Keep each recognized word together with its position so field values can be read by layout.
    words = []
    for i, text in enumerate(data['text']):
        text = text.strip()
        if not text:
            continue

        words.append({
            'text': text,
            'normalized': _normalize_ocr_text(text),
            'left': data['left'][i],
            'top': data['top'][i],
            'width': data['width'][i],
            'height': data['height'][i],
        })

    return words

def get_text_field_from_image(image, field, scale=1, config=''):
    logging.info(f"Reading field '{field}' from {image}")
    data = get_data_from_image(image, scale, config=config)
    return get_text_field_from_data(data, field)

def get_text_field_from_data(data, field):
    """Read a table-like UI row from previously recognized OCR data."""
    words = _get_ocr_words(data)
    expected_words = [_normalize_ocr_text(word) for word in field.split()]
    label_found = False

    for i in range(len(words)):
        label_words = words[i:i + len(expected_words)]
        if len(label_words) != len(expected_words):
            continue

        label_text = [word['normalized'] for word in label_words]
        if label_text != expected_words:
            continue

        label_found = True
        label_right = max(word['left'] + word['width'] for word in label_words)
        label_center_y = sum(word['top'] + word['height'] / 2 for word in label_words) / len(label_words)
        label_height = max(word['height'] for word in label_words)
        row_tolerance = max(20, label_height)

        # The value is expected to be horizontally after the label and vertically aligned with it.
        value_words = [
            word for word in words
            if word['left'] > label_right
            and abs((word['top'] + word['height'] / 2) - label_center_y) <= row_tolerance
        ]
        value_words.sort(key=lambda word: word['left'])

        if value_words:
            value = ' '.join(word['text'] for word in value_words)
            logging.info(f"Field '{field}' value: {value}")
            return value

    recognized_text = get_text(data)
    if not label_found:
        raise AssertionError(f"Field '{field}' was not found in image. Recognized text: {recognized_text}")
    raise AssertionError(f"Value for field '{field}' was not found in image. Recognized text: {recognized_text}")

def is_text_on_the_screen(screenshot, text, scale=1, ignore_case=True, precision=100, config=''):
    logging.info("Searching " + text)
    data = get_data_from_image(screenshot, scale, config=config)
    return is_text_in_parsed_image_data(data=data, text=text, ignore_case=ignore_case, precision=precision)

def is_text_in_parsed_image_data(data, text, ignore_case=True, precision=100):
    text_from_image = get_text(data)
    joined_text_from_image = ''.join(text_from_image)
    return text_matches(text=joined_text_from_image, substring_to_find=text, ignore_case=ignore_case, precision=precision)

def is_image_on_the_screen(screenshot, image, confidence=0.99):
    logging.info("Searching " + image)
    return locate(image, screenshot, confidence=confidence) is not None

def _parse_precision(precision):
    precision = int(precision)
    if not 0 <= precision <= 100:
        raise ValueError(f"precision must be between 0 and 100, {precision} was passed")
    return precision

def _find_best_ocr_match(words, text, precision, ignore_case):
    expected = _normalize_ocr_text(text, ignore_case)
    expected_word_count = max(1, len(text.split()))

    max_window_size = min(len(words), expected_word_count + 2)
    best_match = None
    best_score = -1

    for window_size in range(1, max_window_size + 1):
        for i in range(len(words) - window_size + 1):
            candidate_words = words[i:i + window_size]
            candidate_text = ' '.join(word['text'] for word in candidate_words)
            candidate = _normalize_ocr_text(candidate_text, ignore_case)
            if  candidate:
                if len(candidate) >= len(expected):
                    score = fuzz.partial_ratio(expected, candidate)
                else:
                    score = fuzz.ratio(expected, candidate)
                if score > best_score:
                    best_score = score
                    best_match = candidate_words, candidate_text

    if best_match is None or best_score < precision:
        raise AssertionError(
            f"Text '{text}' not found on screen. "
            f"Best match score: {best_score:.1f}%"
        )

    matched_words, matched_text = best_match
    return matched_words, matched_text, best_score

def locate_text(screenshot, text, scale=1, precision=100, ignore_case=True, config=''):
    logging.info(f"Searching for '{text}'")
    precision = _parse_precision(precision)
    data = get_data_from_image(screenshot, scale, config=config)
    words = _get_ocr_words(data)

    matched_words, matched_text, best_score = _find_best_ocr_match(
        words=words,text=text,precision=precision, ignore_case=ignore_case
    )

    left = min(word['left'] for word in matched_words)
    top = min(word['top'] for word in matched_words)
    right = max(word['left'] + word['width'] for word in matched_words)
    bottom = max(word['top'] + word['height'] for word in matched_words)

    x = left // scale
    y = top // scale
    w = (right - left) // scale
    h = (bottom - top) // scale
    text_center = (x + w // 2, y + h // 2)

    logging.info(
        f"Looking for '{text}' with precision {precision}%. "
        f"Best match: '{matched_text}'; Score: {best_score:.1f}%; "
        f"Location: {text_center}"
    )
    _log_imperfect_text_match(text, matched_text, best_score, precision)
    return convert_resolution(text_center)

def convert_resolution(coordinates):
    # Currently default screenshot image resolution is 1920x1200
    # but ydotool mouse movement resolution was tested to be 960x600.
    # Testing shows that this scaling ratio stays fixed even if changing the display resolution:
    # ydotool mouse resolution changes in relation to display resolution.
    # Hence we can use the hardcoded value.
    scaling_factor = 2
    mouse_coordinates = {
        'x': int(coordinates[0] / scaling_factor),
        'y': int(coordinates[1] / scaling_factor)
    }
    return mouse_coordinates

def locate_on_screen_keyboard_keys(screenshot, image_dir, *keys):
    """Locate text keys and Shift/Backspace icons in one screenshot; return ydotool coordinates."""
    image = Image.open(screenshot)
    # The docked COSMIC keyboard's key labels fit in the bottom 30% of the tested screen.
    # Restrict OCR to it: recognizing the whole desktop missed individual key labels.
    keyboard_top = image.height * 7 // 10
    keyboard = image.crop((0, keyboard_top, image.width, image.height))
    scale = 2
    keyboard = keyboard.resize((keyboard.width * scale, keyboard.height * scale), Image.BICUBIC)
    # Sparse-text mode recognizes the widely spaced key labels independently.
    data = pytesseract.image_to_data(keyboard, config='--psm 11', output_type=pytesseract.Output.DICT)
    words = _get_ocr_words(data)
    coordinates = {}
    for key in keys:
        matches = [word for word in words if word['text'].casefold() == key.casefold()]
        if len(matches) != 1:
            raise AssertionError(f"Expected one exact OCR match for OSK key '{key}', got {len(matches)}")
        word = matches[0]
        x = (word['left'] + word['width'] / 2) / scale
        y = keyboard_top + (word['top'] + word['height'] / 2) / scale
        coordinates[key] = convert_resolution((x, y))

    # These keys have icons instead of text labels; use the same screenshot for image matching.
    for key, filename in [('Shift', 'osk-shift.png'), ('Backspace', 'osk-backspace.png')]:
        coordinates[key] = locate_image(screenshot, os.path.join(image_dir, filename), 0.90)
    logging.info(f"OSK key coordinates: {coordinates}")
    return coordinates

def convert_app_icon(crop, background, resize='none', input_file='icon.svg', output_file='icon.png'):
    command = ['magick']
    if background != "none":
        command.extend(['-background', background])
    command.append(input_file)
    if resize != "none":
        command.extend(['-resize', resize])
    command.extend(['-gravity', 'center', '-extent', '{}x{}'.format(crop, crop), output_file])
    subprocess.run(command)
    return

def convert_image(input_file, output_file=None, options=''):
    """Process an image with ImageMagick options; output format follows the file extension."""
    if not output_file:
        output_file = input_file
    command = ['magick', os.path.abspath(input_file), *shlex.split(options), os.path.abspath(output_file)]
    subprocess.run(command, check=True)

def negate_app_icon(input_file, output_file):
    subprocess.run(['magick', input_file, '-negate', output_file])

def generate_ydotool_key_command(key_combination):
    # Returns a `key ...` command string for the given key combination,
    # e.g. generate_ydotool_key_command("LEFTMETA+LEFTSHIFT+ESC") -> 'key 125:1 42:1 1:1 1:0 42:0 125:0'
    keys = key_combination.split("+")
    key_codes = []
    for key in keys:
        key = key.strip().upper()
        full_key = f"KEY_{key}"
        if not hasattr(ecodes, full_key):
            raise ValueError(f"Unknown key: {key} (tried {full_key})")
        key_codes.append(getattr(ecodes, full_key))

    press_events = [f"{code}:1" for code in key_codes]
    release_events = [f"{code}:0" for code in reversed(key_codes)]

    return "key " + " ".join(press_events + release_events)

def crop_image(screenshot_path,  output_path, left = None, top = None, right = None,  bottom = None):
    """Save a crop with exclusive right and bottom bounds. None keeps the corresponding edge."""
    image = cv2.imread(screenshot_path)
    height, width = image.shape[:2]
    left = 0 if left is None else int(left)
    top = 0 if top is None else int(top)
    right = width if right is None else int(right)
    bottom = height if bottom is None else int(bottom)
    if not (0 <= left < right <= width and 0 <= top < bottom <= height):
        raise ValueError(f"Invalid crop bounds {(left, top, right, bottom)} for image {width}x{height}")

    if not cv2.imwrite(output_path, image[top:bottom, left:right]):
        raise OSError(f"Could not save cropped image: {output_path}")
    return output_path

def crop_image_around_coordinates(screenshot_path, output_path, center_x, center_y, tolerance, scale=2):
    """Crop around mouse coordinates; default scale 2 matches the screenshot's doubled mouse resolution."""
    image = cv2.imread(screenshot_path)
    height, width = image.shape[:2]
    center_x = int(center_x) * scale
    center_y = int(center_y) * scale
    tolerance = int(tolerance) * scale
    left = max(0, center_x - tolerance)
    top = max(0, center_y - tolerance)
    right = min(width, center_x + tolerance)
    bottom = min(height, center_y + tolerance)
    if left >= right or top >= bottom:
        raise ValueError(f"Crop around ({center_x}, {center_y}) is outside image bounds {width}x{height}")

    if not cv2.imwrite(output_path, image[top:bottom, left:right]):
        raise OSError(f"Could not save cropped image: {output_path}")
    return output_path

def detect_header_state(screenshot):
    """Detect a window title bar's state from a cropped screenshot.

    Check for active (RGB 235, 235, 235) before inactive (RGB 112, 112, 112).
    A state requires at least 10 pixels within 5 levels per channel of its
    expected color. Return "unknown" if neither color meets the threshold.
    """
    with Image.open(screenshot) as source:
        image = source.convert("RGB")

    colors = image.getcolors(maxcolors=image.width * image.height)
    # Antialiased white letters can also contain gray pixels.
    for state, expected in (("active", 235), ("inactive", 112)):
        matches = [
            (count, rgb[1])
            for count, rgb in colors
            if all(abs(channel - expected) <= 5 for channel in rgb)
        ]
        if sum(count for count, _ in matches) >= 10:
            return state
    return "unknown"

def get_top_panel_bottom(screenshot_path, icons_dir):
    """Return the bottom of the top panel in screenshot pixels, using its power icon."""
    box = locate(f"{icons_dir}/power.png", screenshot_path, confidence=0.95)
    return box.top + box.height

def get_diff_images(screenshot_path1, screenshot_path2, exclude_top_panel=True, exclude_bottom_panel=True, padding=0):
    screenshot1 = cv2.imread(screenshot_path1)
    screenshot2 = cv2.imread(screenshot_path2)

    diff = cv2.absdiff(screenshot1, screenshot2)

    mask = numpy.any(diff > 20, axis=2)
    icons_dir = BuiltIn().get_variable_value("${ICONS_DIR}")

    if exclude_top_panel:
        panel_bottom = get_top_panel_bottom(screenshot_path1, icons_dir)
        mask[:panel_bottom, :] = False

    if exclude_bottom_panel:
        box = locate(
            f"{icons_dir}/launcher.png",
            screenshot_path1,
            confidence=0.95,
        )
        panel_top = max(0, box.top - 10)  # locates looks for the icon, but panel is wider, so applying some padding
        mask[panel_top:, :] = False

    ys, xs = numpy.nonzero(mask)
    if xs.size == 0:
        raise AssertionError("No changes detected")

    height, width = screenshot2.shape[:2]
    x = max(0, int(xs.min()) - padding)
    y = max(0, int(ys.min()) - padding)
    right = min(width, int(xs.max()) + padding)
    bottom = min(height, int(ys.max()) + padding)

    screenshot_base = os.path.splitext(screenshot_path2)[0]
    cropped_screen_path = f"{screenshot_base}_cropped.png"  # png avoids additional JPEG compression
    return crop_image(screenshot_path2, cropped_screen_path,x, y, right, bottom)
