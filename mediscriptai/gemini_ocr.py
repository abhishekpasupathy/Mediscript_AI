from google import genai
from PIL import Image
import os

client = genai.Client(api_key=os.getenv("GOOGLE_API_KEY"))

def run_ocr(image_path):
    image = Image.open(image_path)

    prompt = """
    Extract all text from this prescription image.
    Return only plain text.
    No explanation.
    """

    import time

    try:
        response = client.models.generate_content(
            model="gemini-2.0-flash",
            contents=[prompt, image]
        )
    except Exception as e:
        print("⚠️ Rate limit hit. Retrying in 60 seconds...")
        time.sleep(60)

        response = client.models.generate_content(
            model="gemini-2.0-flash",
            contents=[prompt, image]
        )

    return response.text


if __name__ == "__main__":
    text = run_ocr("test.jpg")
    print("\n📄 OCR Output:\n")
    print(text)
