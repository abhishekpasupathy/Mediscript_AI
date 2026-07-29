from paddleocr import PaddleOCR
ocr = PaddleOCR(show_log=False)
result = ocr.ocr('test.jpg')
for line in result:
    if line:
        for item in line:
            text, conf = item[1]
            print(f'[{conf*100:.0f}%] {text}')
