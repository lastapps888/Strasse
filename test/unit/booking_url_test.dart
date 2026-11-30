import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/places/booking_page.dart';

void main() {
  const hotel = Poi(
    place: Place(
      id: 'osm:node/1',
      name: 'Hôtel du Parc',
      point: GeoPoint(45.7640, 4.8357),
      address: '12 rue Exemple, Lyon, France',
    ),
    kind: PoiKind.hotel,
    source: 'osm',
  );

  const restaurant = Poi(
    place: Place(
      id: 'osm:node/2',
      name: 'Restaurant des Halles',
      point: GeoPoint(45.7640, 4.8357),
      address: '5 place Exemple, Lyon, France',
    ),
    kind: PoiKind.restaurant,
    source: 'osm',
  );

  test('hotel without a direct reservation link opens a Booking.com search', () {
    final url = bookingUrlFor(hotel, 'link-official');

    expect(url, startsWith('https://www.booking.com/searchresults.html?ss='));
    expect(url, contains('H%C3%B4tel'));
    expect(url, contains('Lyon'));
  });

  test('restaurant without a direct reservation link opens a reservation search', () {
    final url = bookingUrlFor(restaurant, 'link-official');

    expect(url, startsWith('https://www.google.com/search?q='));
    expect(url, contains('restaurant'));
    expect(url, contains('r%C3%A9servation'));
  });

  test('an actual reservation URL takes priority over a general search', () {
    final withReservation = Poi(
      place: restaurant.place,
      kind: PoiKind.restaurant,
      source: 'osm',
      reservationUrl: 'https://restaurant.example/reserver',
    );

    expect(
      bookingUrlFor(withReservation, 'link-official'),
      'https://restaurant.example/reserver',
    );
  });

  test('Booking.com and TheFork adapters keep a useful fallback for restaurants', () {
    expect(
      bookingUrlFor(restaurant, 'link-booking'),
      startsWith('https://www.google.com/search?q='),
    );
    expect(
      bookingUrlFor(restaurant, 'link-thefork'),
      contains('site%3Athefork.fr'),
    );
  });
}
