class ActiveSupport::TimeZone
    def to_s_with_dst
      dst = [
          'Adelaide', 'Alaska', 'Amsterdam', 'Athens', 'Atlantic Time (Canada)', 'Auckland', 'Azores', 'Belgrade',
          'Berlin', 'Bern', 'Bratislava', 'Brussels', 'Bucharest', 'Budapest', 'Canberra', 'Casablanca',
          'Central Time (US & Canada)', 'Chatham Is.', 'Chihuahua', 'Copenhagen', 'Dublin',
          'Eastern Time (US & Canada)', 'Edinburgh', 'Fiji', 'Greenland', 'Guadalajara', 'Guam', 'Helsinki', 'Hobart',
          'Indiana (East)', 'Jerusalem', 'Kyiv', 'Lisbon', 'Ljubljana', 'London', 'Madrid', 'Mazatlan', 'Melbourne',
          'Mexico City', 'Monterrey', 'Mountain Time (US & Canada)', 'Newfoundland', 'Pacific Time (US & Canada)',
          'Paris', 'Prague', 'Riga', 'Rome', 'Samoa', 'Sarajevo', 'Skopje', 'Sofia', 'Stockholm', 'Sydney', 'Tallinn',
          'Tehran', 'Tijuana', 'Vienna', 'Vilnius', 'Warsaw', 'Wellington', 'Zagreb'
      ]

      if name.in?(dst)
        "(GMT#{formatted_offset}/DST: GMT#{self.class.seconds_to_utc_offset(utc_offset.to_i + 3600)}) #{name}"
      else
      	"(GMT#{formatted_offset}) #{name}"
      end
    end
end
