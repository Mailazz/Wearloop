import 'package:flutter/material.dart';

const kCategories = {
  'men': 'Men',
  'women': 'Women',
  'footwear_men': "Men's footwear",
  'footwear_women': "Women's footwear",
  'women_accessories': "Women's accessories",
  'kids': 'Kids',
  'old_age': 'Old age',
  'bags': 'Bags',
};
const kStyles = {'eastern': 'Eastern', 'western': 'Western', 'fusion': 'Fusion'};
const kOccasions = {
  'wedding': 'Wedding',
  'nikkah': 'Nikkah',
  'mehndi': 'Mehndi',
  'barat': 'Barat',
  'walima': 'Walima',
  'engagement': 'Engagement',
  'party': 'Party',
  'formal': 'Formal',
  'casual': 'Casual',
  'eid': 'Eid',
};
const kConditions = {
  'new_with_tags': 'New with tags',
  'like_new': 'Like new',
  'good': 'Good',
  'fair': 'Fair',
};
const kDelivery = {'pickup': 'Pickup', 'courier': 'Courier', 'both': 'Pickup or courier'};
const kBrandTypes = {
  'named': 'Brand',
  'local_no_name': 'Local / no brand',
  'custom_made': 'Custom made',
};

const kCities = [
  'Islamabad', 'Rawalpindi', 'Lahore', 'Karachi', 'Faisalabad', 'Multan',
  'Peshawar', 'Quetta', 'Sialkot', 'Gujranwala', 'Hyderabad', 'Bahawalpur',
  'Sargodha', 'Abbottabad', 'Murree', 'Other',
];

List<String> sizesFor(String? category) {
  switch (category) {
    case 'footwear_men':
    case 'footwear_women':
      return ['36', '37', '38', '39', '40', '41', '42', '43', '44'];
    case 'kids':
      return ['0-6M', '6-12M', '1-2Y', '2-3Y', '3-4Y', '5-6Y', '7-8Y', '9-10Y', '11-12Y'];
    case 'women_accessories':
    case 'bags':
      return ['One size'];
    default:
      return ['XS', 'S', 'M', 'L', 'XL', 'XXL', 'Free size'];
  }
}

const kAllSizes = [
  'XS', 'S', 'M', 'L', 'XL', 'XXL', 'Free size', 'One size',
  '36', '37', '38', '39', '40', '41', '42', '43', '44',
  '0-6M', '6-12M', '1-2Y', '2-3Y', '3-4Y', '5-6Y', '7-8Y', '9-10Y', '11-12Y',
];

class Swatch {
  final String name;
  final Color color;
  const Swatch(this.name, this.color);
}

const kSwatches = [
  Swatch('Black', Color(0xFF111111)),
  Swatch('White', Color(0xFFFFFFFF)),
  Swatch('Ivory', Color(0xFFFFFFF0)),
  Swatch('Cream', Color(0xFFF5E6CC)),
  Swatch('Beige', Color(0xFFD9C3A5)),
  Swatch('Gold', Color(0xFFC9A24B)),
  Swatch('Silver', Color(0xFFC0C0C0)),
  Swatch('Peach', Color(0xFFF6B79A)),
  Swatch('Pink', Color(0xFFF4A6B7)),
  Swatch('Blush', Color(0xFFF2C9D0)),
  Swatch('Rose', Color(0xFFD9708A)),
  Swatch('Red', Color(0xFFC62828)),
  Swatch('Maroon', Color(0xFF6B0F28)),
  Swatch('Burgundy', Color(0xFF800020)),
  Swatch('Orange', Color(0xFFEF7D2D)),
  Swatch('Mustard', Color(0xFFD4A017)),
  Swatch('Yellow', Color(0xFFF2D335)),
  Swatch('Green', Color(0xFF3E8E41)),
  Swatch('Olive', Color(0xFF6B7A2F)),
  Swatch('Emerald', Color(0xFF0F7B5F)),
  Swatch('Teal', Color(0xFF1F8A8A)),
  Swatch('Sky Blue', Color(0xFF7EC8E3)),
  Swatch('Blue', Color(0xFF2A62B8)),
  Swatch('Navy', Color(0xFF1B2A4E)),
  Swatch('Purple', Color(0xFF7B3FA0)),
  Swatch('Lavender', Color(0xFFC5B3E6)),
  Swatch('Brown', Color(0xFF7A4B2A)),
  Swatch('Grey', Color(0xFF8C8C8C)),
];

Color? swatchColor(String? name) {
  if (name == null) return null;
  for (final s in kSwatches) {
    if (s.name.toLowerCase() == name.toLowerCase()) return s.color;
  }
  return null;
}

const kReportReasons = [
  'Fake or misleading listing',
  'Scam or asks for advance payment',
  'Stolen photos',
  'Inappropriate content',
  'Harassment or abuse',
  'Spam',
  'Other',
];